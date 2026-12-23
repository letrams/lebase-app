import AppKit
import Combine
import ImageIO
import Quartz
import SwiftUI
import UniformTypeIdentifiers
import ZvodCore

// MAIN-41a — зображення в хвостах і нотатках: ⌘V або перетягування у ⌥Space, поле нової задачі, коментар, нотатку
// Inbox і поле агента (тред). Файл копіюється в базу одразу при вставленні (скріншот з мініатюри macOS зникне за мить),
// у md іде звичайний відносний лінк. Рішення — `Attachments` у ядрі, спека — docs/specs/attachments.md.

// MARK: - Копіювання в базу (поза головним потоком — колбек перетягування)

enum AttachmentStore {
    private static let lock = NSLock()

    /// Скопіювати файл / записати дані в `<folder>/<yyyy-MM-dd-slug-N>.<ext>`; повертає шлях від кореня бази.
    static func save(from source: URL? = nil, data: Data? = nil, ext: String, folder: String, hint: String, root: URL) throws -> String {
        lock.lock(); defer { lock.unlock() }
        try LebaseFormat.guardWritable()
        let fm = FileManager.default
        let dir = root.appendingPathComponent(folder)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let name = Attachments.fileName(hint: hint, ext: ext) { fm.fileExists(atPath: dir.appendingPathComponent($0).path) }
        let dest = dir.appendingPathComponent(name)
        if let data { try data.write(to: dest, options: .withoutOverwriting) }
        else if let source { try fm.copyItem(at: source, to: dest) }
        return folder + "/" + name
    }

    /// Тимчасова копія (завеликий / не зображення — поки людина вирішує): мініатюра скріншота зникне раніше.
    static func stage(_ source: URL) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("lebase-attachments", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dest = dir.appendingPathComponent(UUID().uuidString + "-" + source.lastPathComponent)
        try FileManager.default.copyItem(at: source, to: dest)
        return dest
    }

    /// «стиснути»: JPEG, довша сторона менша з кожною спробою, доки не влізе в 10 МБ.
    static func compress(_ url: URL) -> Data? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        for side in [4096, 3200, 2560, 2048, 1600, 1200] {
            let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                         kCGImageSourceThumbnailMaxPixelSize: side,
                                         kCGImageSourceCreateThumbnailWithTransform: true]
            guard let img = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
            let out = NSMutableData()
            guard let dst = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
            CGImageDestinationAddImage(dst, img, [kCGImageDestinationLossyCompressionQuality: 0.82] as CFDictionary)
            guard CGImageDestinationFinalize(dst) else { return nil }
            if out.length <= Attachments.maxBytes { return out as Data }
        }
        return nil
    }

    /// Зображення з буфера (TIFF від скріншота в буфер, PNG з браузера) → PNG.
    static func png(from data: Data) -> Data? {
        if data.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return data }
        return NSBitmapImageRep(data: data)?.representation(using: .png, properties: [:])
    }
}

// MARK: - Чернетка вкладень одного поля

@MainActor
final class AttachmentDraft: ObservableObject {
    enum Status: Equatable {
        case copying
        case ready(path: String)
        case tooBig(bytes: Int)
        case notImage
        case failed(String)
    }

    struct Item: Identifiable, Equatable {
        let id = UUID()
        var name: String
        var status: Status
        /// Тимчасова копія для «стиснути» / «прикріпити як файл».
        var staged: URL?
        var folder: String
        var isPrivate: Bool { Attachments.isPrivate(folder, privatePaths: PrivatePaths.current) }
    }

    /// Своя папка замість `attachments/` (референси модуля — чернетка розмови, `ModuleRefs.draftFolder`).
    var destination: (() -> String)?
    /// Файл з приватної зони не брати взагалі (референс модуля): `.failed` з цим текстом.
    var privateRefusal: String?

    /// Куди покласти файл з `source`; nil — відмова (приватне, а поле його не бере).
    private func target(for source: URL?) -> String? {
        let folder = Attachments.folder(forSource: source, root: root, privatePaths: PrivatePaths.current)
        if folder != Attachments.folder { return privateRefusal == nil ? folder : nil }
        return destination?() ?? folder
    }

    @Published private(set) var items: [Item] = []
    /// Текст поля — з нього ім'я файлу, якщо назва файлу нічого не каже («Screenshot …»).
    var hintText: () -> String = { "" }

    var isEmpty: Bool { items.isEmpty }
    var readyPaths: [String] { items.compactMap { if case .ready(let p) = $0.status { return p } else { return nil } } }
    var isCopying: Bool { items.contains { $0.status == .copying } }

    private var root: URL { AppModel.shared.lebase.root }
    private var forwarding: AnyCancellable?

    /// Зміни чернетки — і власнику (стан поля), щоб кнопка «↑» і «2 зображення ·» оновлювались.
    func forward(to owner: ObservableObjectPublisher) {
        forwarding = objectWillChange.sink { [weak owner] in owner?.send() }
    }

    /// Файл з Finder / мініатюри скріншота: копія — одразу, тут же (до виходу з обробника).
    func add(file url: URL) {
        guard let folder = target(for: url) else {
            let id = placeholder(name: url.lastPathComponent, folder: Attachments.folder)
            apply(.init(status: .failed(privateRefusal ?? ""), name: url.lastPathComponent), to: id)
            return
        }
        let id = placeholder(name: url.lastPathComponent, folder: folder)
        let hint = Attachments.hint(sourceName: url.lastPathComponent, text: hintText())
        apply(Self.ingest(url, folder: folder, hint: hint, root: root), to: id)
    }

    /// Перетягування: провайдери віддають URL / дані у фоні — копіюємо там же, без переходу на головний потік.
    func drop(_ providers: [NSItemProvider]) -> Bool {
        var took = false
        let r = root, text = hintText(), zones = PrivatePaths.current
        let custom = destination?(), refusal = privateRefusal
        for p in providers {
            if p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                took = true
                let id = placeholder(name: "…", folder: Attachments.folder)
                _ = p.loadDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier) { data, _ in
                    guard let data, let url = URL(dataRepresentation: data, relativeTo: nil) else {
                        DispatchQueue.main.async { MainActor.assumeIsolated { self.apply(.init(status: .failed(Attachments.Failure.vanished.text), name: "файл"), to: id) } }
                        return
                    }
                    var folder = Attachments.folder(forSource: url, root: r, privatePaths: zones)
                    if folder != Attachments.folder, let refusal {
                        DispatchQueue.main.async { MainActor.assumeIsolated { self.apply(.init(status: .failed(refusal), name: url.lastPathComponent), to: id) } }
                        return
                    }
                    if folder == Attachments.folder, let custom { folder = custom }
                    let result = Self.ingest(url, folder: folder, hint: Attachments.hint(sourceName: url.lastPathComponent, text: text), root: r)
                    DispatchQueue.main.async { MainActor.assumeIsolated { self.apply(result, to: id, folder: folder) } }
                }
            } else if p.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                took = true
                let folder = custom ?? Attachments.folder
                let id = placeholder(name: "зображення", folder: folder)
                _ = p.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                    let result = Self.ingest(data: data, folder: folder, hint: Attachments.hint(sourceName: nil, text: text), root: r)
                    DispatchQueue.main.async { MainActor.assumeIsolated { self.apply(result, to: id) } }
                }
            }
        }
        return took
    }

    /// ⌘V: файли з буфера (Finder) або зображення без тексту (скріншот у буфер). true — вставлення наше.
    func paste(_ pb: NSPasteboard = .general) -> Bool {
        let urls = (pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        if !urls.isEmpty { urls.forEach(add(file:)); return true }
        guard pb.string(forType: .string) == nil,
              let data = pb.data(forType: .png) ?? pb.data(forType: .tiff) else { return false }
        let folder = destination?() ?? Attachments.folder
        let id = placeholder(name: "зображення", folder: folder)
        apply(Self.ingest(data: data, folder: folder, hint: Attachments.hint(sourceName: nil, text: hintText()), root: root), to: id)
        return true
    }

    func remove(_ id: UUID) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        let it = items.remove(at: i)
        if case .ready(let p) = it.status { try? FileManager.default.removeItem(at: root.appendingPathComponent(p)) }
        if let s = it.staged { try? FileManager.default.removeItem(at: s) }
    }

    /// Закрили панель / Esc без запису: скопійоване прибрати, щоб у базі не лишалось сиріт.
    func discard() { items.map(\.id).forEach(remove) }

    /// Записали: шляхи лишаються в базі, чернетка — порожня.
    func take() -> [String] {
        let paths = readyPaths
        for it in items { if let s = it.staged { try? FileManager.default.removeItem(at: s) } }
        items = []
        return paths
    }

    /// «стиснути» (завеликий): JPEG до 10 МБ.
    func compress(_ id: UUID) {
        guard let it = items.first(where: { $0.id == id }), let src = it.staged else { return }
        update(id) { $0.status = .copying }
        let r = root, folder = it.folder, hint = Attachments.hint(sourceName: it.name, text: hintText())
        Task.detached {
            let result: Ingest
            if let data = AttachmentStore.compress(src),
               let p = try? AttachmentStore.save(data: data, ext: "jpg", folder: folder, hint: hint, root: r) {
                result = Ingest(status: .ready(path: p), name: it.name)
            } else {
                result = Ingest(status: .failed(Attachments.Failure.compress.text), name: it.name)
            }
            await MainActor.run { self.apply(result, to: id, dropStaged: true) }
        }
    }

    /// «Не зображення — прикріпити як файл?» → так: лінк `[назва](attachments/…)`.
    func attachAsFile(_ id: UUID) {
        guard let it = items.first(where: { $0.id == id }), let src = it.staged else { return }
        let bytes = (try? src.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        if case .tooBig(let b) = Attachments.check(name: it.name, bytes: bytes, asFile: true) {
            update(id) { $0.status = .tooBig(bytes: b) }; return
        }
        let ext = (it.name as NSString).pathExtension
        let hint = Attachments.hint(sourceName: it.name, text: hintText())
        do {
            let p = try AttachmentStore.save(from: src, ext: ext, folder: it.folder, hint: hint, root: root)
            apply(Ingest(status: .ready(path: p), name: it.name), to: id, dropStaged: true)
        } catch {
            update(id) { $0.status = .failed(Attachments.failure(copyError: error).text) }
        }
    }

    // MARK: -

    struct Ingest: Sendable {
        var status: Status
        var name: String
        var staged: URL? = nil
    }

    /// Перевірка й копія — без головного потоку: що влазить, одразу в базу; решта — тимчасовою копією.
    nonisolated static func ingest(_ url: URL, folder: String, hint: String, root: URL) -> Ingest {
        let name = url.lastPathComponent
        let bytes = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        var isDir: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
        if let f = Attachments.sourceFailure(exists: exists, isDirectory: isDir.boolValue) { return Ingest(status: .failed(f.text), name: name) }
        do {
            switch Attachments.check(name: name, bytes: bytes) {
            case .ok:
                let p = try AttachmentStore.save(from: url, ext: url.pathExtension, folder: folder, hint: hint, root: root)
                return Ingest(status: .ready(path: p), name: name)
            case .tooBig(let b):
                return Ingest(status: .tooBig(bytes: b), name: name, staged: try AttachmentStore.stage(url))
            case .notImage:
                return Ingest(status: .notImage, name: name, staged: try AttachmentStore.stage(url))
            }
        } catch let e as LebaseFormatError {
            return Ingest(status: .failed(e.localizedDescription), name: name)
        } catch {
            return Ingest(status: .failed(Attachments.failure(copyError: error).text), name: name)
        }
    }

    nonisolated static func ingest(data: Data?, folder: String = Attachments.folder, hint: String, root: URL) -> Ingest {
        guard let data, let png = AttachmentStore.png(from: data) else { return Ingest(status: .failed("Не вдалося прочитати зображення"), name: "зображення") }
        if png.count > Attachments.maxBytes {
            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("lebase-attachments-\(UUID().uuidString).png")
            try? png.write(to: tmp)
            return Ingest(status: .tooBig(bytes: png.count), name: "зображення.png", staged: tmp)
        }
        do {
            return Ingest(status: .ready(path: try AttachmentStore.save(data: png, ext: "png", folder: folder, hint: hint, root: root)), name: "зображення.png")
        } catch {
            return Ingest(status: .failed(error.localizedDescription), name: "зображення.png")
        }
    }

    private func placeholder(name: String, folder: String) -> UUID {
        let it = Item(name: name, status: .copying, folder: folder)
        items.append(it)
        return it.id
    }

    private func apply(_ r: Ingest, to id: UUID, folder: String? = nil, dropStaged: Bool = false) {
        guard items.contains(where: { $0.id == id }) else {
            // Поле вже закрили — не лишати сиріт.
            if case .ready(let p) = r.status { try? FileManager.default.removeItem(at: root.appendingPathComponent(p)) }
            if let s = r.staged { try? FileManager.default.removeItem(at: s) }
            return
        }
        update(id) { it in
            if dropStaged, let s = it.staged { try? FileManager.default.removeItem(at: s); it.staged = nil }
            it.status = r.status
            it.name = r.name
            if let s = r.staged { it.staged = s }
            if let folder { it.folder = folder }
        }
    }

    private func update(_ id: UUID, _ f: (inout Item) -> Void) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        f(&items[i])
    }
}

// MARK: - ⌘V у полі з вкладеннями

/// Один локальний монітор ⌘V на аппку: поле у фокусі реєструє свою чернетку (`focus`), і якщо в буфері файл
/// або зображення без тексту — вставлення забирає чернетка, текст не чіпається. Інакше ⌘V іде полю як завжди.
@MainActor
final class AttachmentPaste {
    static let shared = AttachmentPaste()
    private weak var active: AttachmentDraft?
    /// Вікно поля: ⌘V в іншому вікні (⌥Space сховали, а фокус лишився) чернетка не забирає.
    private weak var window: NSWindow?
    private var monitor: Any?

    func focus(_ draft: AttachmentDraft, _ on: Bool, window w: NSWindow? = nil) {
        if on { active = draft; window = w ?? NSApp.keyWindow; install() } else if active === draft { active = nil; window = nil }
    }

    private func install() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self, let draft = self.active, e.keyCode == 9,   // V
                  let w = self.window, w === NSApp.keyWindow, w.isVisible,
                  e.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
                  draft.paste() else { return e }
            return nil
        }
    }
}

extension View {
    /// Перетягування файлів і зображень у поле — у чернетку вкладень (MAIN-41a).
    func attachmentDrop(_ draft: AttachmentDraft) -> some View {
        onDrop(of: [.fileURL, .image], isTargeted: nil) { draft.drop($0) }
    }
}

// MARK: - Мініатюри в полі

/// Ряд мініатюр 72 × 48 з «×» і стани під ним: «Вставляю…», «Завеликий · стиснути», «Не зображення — прикріпити
/// як файл?», «У приватній зоні…» (MAIN-41a, «Стани вставлення»).
struct AttachmentStrip: View {
    @ObservedObject var draft: AttachmentDraft
    var body: some View {
        if !draft.items.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    ForEach(draft.items) { it in tile(it) }
                }
                .padding(.top, 6)
                ForEach(draft.items.filter(needsNote)) { it in note(it) }
            }
        }
    }

    private func needsNote(_ it: AttachmentDraft.Item) -> Bool {
        if case .ready = it.status { return it.isPrivate }
        return true
    }

    private func tile(_ it: AttachmentDraft.Item) -> some View {
        ZStack {
            switch it.status {
            case .ready(let p) where !it.isPrivate:
                AttachmentThumb(path: p, width: 72, height: 48)
            case .notImage:
                RoundedRectangle(cornerRadius: 8).strokeBorder(Z.line, style: StrokeStyle(lineWidth: 1, dash: [3]))
                    .overlay(Text((it.name as NSString).pathExtension.uppercased()).font(.z(size: 11, weight: .semibold)).foregroundStyle(Z.faint))
            case .failed:
                // Помилка — червона рамка мініатюри, текст — рядком під рядом (по одному на файл).
                RoundedRectangle(cornerRadius: 8).fill(Z.red.opacity(0.08))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Z.red.opacity(0.5)))
                    .overlay(Text("!").font(.z(size: 13, weight: .bold)).foregroundStyle(Z.red))
            default:
                placeholderTile
            }
            if it.status == .copying { ProgressView().controlSize(.small).tint(Z.accent) }
            if it.isPrivate, case .ready = it.status { Image(systemName: "lock").font(.z(size: 13)).foregroundStyle(Z.text) }
        }
        .frame(width: 72, height: 48)
        .overlay(alignment: .topTrailing) {
            Button { draft.remove(it.id) } label: {
                Image(systemName: "xmark").font(.z(size: 8, weight: .bold)).foregroundStyle(Z.text)
                    .frame(width: 16, height: 16).background(Z.track, in: Circle())
            }
            .buttonStyle(.plain)
            .offset(x: 6, y: -6)
            .help("Прибрати")
            .accessibilityLabel("Прибрати вкладення \(it.name)")
        }
    }

    private var placeholderTile: some View {
        RoundedRectangle(cornerRadius: 8).fill(Z.raised)
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Z.line))
    }

    @ViewBuilder private func note(_ it: AttachmentDraft.Item) -> some View {
        HStack(spacing: 6) {
            switch it.status {
            case .copying:
                Text("Вставляю… — копіюю файл у базу, поки він не зник").foregroundStyle(Z.muted)
            case .tooBig(let b):
                Text("Завеликий: \(Attachments.sizeLabel(b)), до \(Attachments.sizeLabel(Attachments.maxBytes))").foregroundStyle(Z.red)
                if Attachments.isImage(it.name) || it.name == "зображення.png" {
                    Text("·").foregroundStyle(Z.faint)
                    Button("стиснути") { draft.compress(it.id) }.buttonStyle(.plain).foregroundStyle(Z.accentText)
                }
            case .notImage:
                Text("«\(it.name)» — не зображення. Прикріпити як файл?").foregroundStyle(Z.yellow).lineLimit(1)
                Button("прикріпити") { draft.attachAsFile(it.id) }.buttonStyle(.plain).foregroundStyle(Z.accentText)
            case .failed(let m):
                // «Файл уже зник — встав ще раз» / «Не вдалося стиснути до 10 МБ» / «Папку не прикріпити»
                // (`Attachments.Failure`); при кількох файлах — з назвою, щоб видно, до якого.
                Text(draft.items.count > 1 && !["…", "файл", "зображення"].contains(it.name) ? "\(it.name): \(m)" : m)
                    .foregroundStyle(Z.red).lineLimit(2)
            case .ready:
                Text("У приватній зоні: файл іде в \(it.folder)/, у задачі — лише назва").foregroundStyle(Z.muted)
            }
        }
        .font(.z(size: 12))
    }
}

// MARK: - Мініатюра файлу з бази

@MainActor
final class ThumbLoader: ObservableObject {
    @Published var image: NSImage?
    private static let cache = NSCache<NSString, NSImage>()

    func load(_ url: URL, maxPixel: Int) async {
        let key = "\(url.path)#\(maxPixel)" as NSString
        if let c = Self.cache.object(forKey: key) { image = c; return }
        let img: CGImage? = await Task.detached(priority: .utility) {
            guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                         kCGImageSourceThumbnailMaxPixelSize: maxPixel,
                                         kCGImageSourceCreateThumbnailWithTransform: true]
            return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
        }.value
        guard let img else { image = nil; return }
        let ns = NSImage(cgImage: img, size: NSSize(width: img.width, height: img.height))
        Self.cache.setObject(ns, forKey: key)
        image = ns
    }
}

/// Мініатюра вкладення (`path` від кореня бази). Приватне, поки зона закрита, — замок і назва, без вмісту.
struct AttachmentThumb: View {
    let path: String
    var width: CGFloat = 120
    var height: CGFloat = 76
    @StateObject private var loader = ThumbLoader()
    @ObservedObject private var zone = PrivateZone.shared

    private var url: URL { AppModel.shared.lebase.root.appendingPathComponent(path) }
    private var locked: Bool { Attachments.isPrivate(path, privatePaths: PrivatePaths.current) && !zone.isUnlocked }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8).fill(Z.raised)
            if !locked, let img = loader.image {
                Image(nsImage: img).resizable().aspectRatio(contentMode: .fill)
                    .frame(width: width, height: height).clipped()
            } else if locked {
                Image(systemName: "lock").font(.z(size: 12)).foregroundStyle(Z.muted)
            } else if !Attachments.isImage(path) {
                Text((path as NSString).pathExtension.uppercased()).font(.z(size: 10, weight: .semibold)).foregroundStyle(Z.faint)
            }
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Z.line))
        .task(id: locked ? "" : path) {
            if !locked, Attachments.isImage(path) { await loader.load(url, maxPixel: Int(max(width, height) * 2)) }
        }
        .accessibilityLabel((path as NSString).lastPathComponent)
    }
}

/// Мініатюри 120 px з кліком на повний розмір (Quick Look) — у треді, нотатці, записі Inbox.
struct AttachmentGallery: View {
    let refs: [Attachments.Ref]
    var body: some View {
        FlowRow {
            ForEach(refs, id: \.path) { r in
                Button { AttachmentPreview.open(r.path, among: refs.map(\.path)) } label: {
                    if r.isImage && !Attachments.isPrivate(r.path, privatePaths: PrivatePaths.current) {
                        AttachmentThumb(path: r.path)
                    } else {
                        fileChip(r)
                    }
                }
                .buttonStyle(.plain)
                .help(r.name)
            }
        }
    }

    private func fileChip(_ r: Attachments.Ref) -> some View {
        let priv = Attachments.isPrivate(r.path, privatePaths: PrivatePaths.current)
        return Label(r.name, systemImage: priv ? "lock" : "doc")
            .font(.z(size: 12)).foregroundStyle(Z.text2).lineLimit(1)
            .padding(.horizontal, 10).frame(height: 28)
            .background(Z.raised, in: Capsule())
            .overlay(Capsule().strokeBorder(Z.line))
    }
}

/// Рядок хвоста: скрепка-зображення з кількістю і перша мініатюра 36 × 24; клік — Quick Look (MAIN-41a «Де видно»).
struct AttachmentBadge: View {
    let refs: [Attachments.Ref]
    var body: some View {
        let first = refs.first { $0.isImage && !Attachments.isPrivate($0.path, privatePaths: PrivatePaths.current) }
        Button { AttachmentPreview.open(refs[0].path, among: refs.map(\.path)) } label: {
            HStack(spacing: 6) {
                Label("\(refs.count)", systemImage: "photo").labelStyle(.titleAndIcon)
                    .font(.z(size: 11)).foregroundStyle(Z.muted)
                if let first { AttachmentThumb(path: first.path, width: 36, height: 24) }
            }
        }
        .buttonStyle(.plain)
        .padding(.top, 1)
        .help(refs.map(\.name).joined(separator: ", "))
        .accessibilityLabel("Вкладення: \(refs.count)")
    }
}

// MARK: - Перегляд

/// Повний розмір — Quick Look; приватне — лише після Touch ID (зона закрита → спершу запит).
@MainActor
enum AttachmentPreview {
    static func open(_ path: String, among paths: [String]) {
        let root = AppModel.shared.lebase.root
        let zones = PrivatePaths.current
        if Attachments.isPrivate(path, privatePaths: zones), !PrivateZone.shared.isUnlocked {
            PrivateZone.shared.unlock()
            return
        }
        let visible = paths.filter { !Attachments.isPrivate($0, privatePaths: zones) || PrivateZone.shared.isUnlocked }
        let urls = visible.map { root.appendingPathComponent($0) }.filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !urls.isEmpty else { AppModel.shared.showToast("Немає файлу: \(path)"); return }
        QuickLook.shared.show(urls, at: urls.firstIndex(of: root.appendingPathComponent(path)) ?? 0)
    }
}

@MainActor
final class QuickLook: NSObject, QLPreviewPanelDataSource {
    static let shared = QuickLook()
    private var urls: [URL] = []

    func show(_ urls: [URL], at index: Int) {
        self.urls = urls
        guard let panel = QLPreviewPanel.shared() else { NSWorkspace.shared.open(urls[index]); return }
        panel.dataSource = self
        panel.reloadData()
        panel.currentPreviewItemIndex = index
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    nonisolated func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        MainActor.assumeIsolated { urls.count }
    }

    nonisolated func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        MainActor.assumeIsolated { urls[index] as NSURL }
    }
}
