import SwiftUI
import ZvodCore

/// Рендер md з lebase: блоки з `MarkdownDoc`, інлайн — `RichText`. `base` — папка, від якої рахуються відносні лінки.
struct MarkdownView: View {
    let doc: MarkdownDoc
    var base: URL?
    var size: CGFloat = 14
    var showFrontmatter = true
    /// Frontmatter чипами «ключ значення» (як у «Базі»), інакше — таблицею.
    var chips = false

    init(text: String, base: URL? = nil, size: CGFloat = 14, showFrontmatter: Bool = true) {
        self.doc = MarkdownDoc.parse(text)
        self.base = base
        self.size = size
        self.showFrontmatter = showFrontmatter
    }

    init(doc: MarkdownDoc, base: URL?, size: CGFloat = 14, chips: Bool = false) {
        self.doc = doc
        self.base = base
        self.size = size
        self.chips = chips
    }

    var body: some View {
        VStack(alignment: .leading, spacing: size * 0.6) {
            if showFrontmatter, !doc.frontmatter.isEmpty {
                if chips { frontmatterChips } else { frontmatter }
            }
            ForEach(Array(doc.blocks.enumerated()), id: \.offset) { _, b in block(b) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var frontmatterChips: some View {
        FlowRow {
            ForEach(doc.frontmatter.filter { !$0.value.isEmpty }, id: \.self) { f in
                HStack(spacing: 4) {
                    Text(f.key).foregroundStyle(Z.muted)
                    RichText(text: f.value, size: 12, base: base)
                }
                .font(.z(size: 12))
                .padding(.horizontal, 8).frame(minHeight: 24)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6))
            }
        }
        .padding(.bottom, 4)
    }

    private var frontmatter: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 3) {
            ForEach(doc.frontmatter.filter { !$0.value.isEmpty }, id: \.self) { f in
                GridRow {
                    Text(f.key).font(.z(size: 11, design: .monospaced)).foregroundStyle(Z.muted)
                    RichText(text: f.value, size: 12, base: base)
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
    }

    @ViewBuilder private func block(_ b: MarkdownDoc.Block) -> some View {
        switch b {
        case .heading(let level, let t):
            RichText(text: t, size: headingSize(level), base: base)
                .fontWeight(level <= 2 ? .bold : .semibold)
                .padding(.top, level <= 2 ? size * 0.5 : size * 0.2)
        case .paragraph(let t):
            withImages(t) { RichText(text: $0, size: size, base: base) }
        case .list(let items):
            VStack(alignment: .leading, spacing: 3) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, it in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        marker(it.marker)
                        withImages(it.text) { RichText(text: $0, size: size, color: isDone(it.marker) ? Z.muted : .primary, base: base) }
                    }
                    .padding(.leading, CGFloat(it.level) * 18)
                }
            }
        case .code(_, let code):
            ScrollView(.horizontal, showsIndicators: false) {
                Text(code).font(.z(size: size - 2, design: .monospaced)).textSelection(.enabled).padding(10)
            }
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6))
        case .quote(let t):
            HStack(spacing: 10) {
                Rectangle().fill(Z.muted.opacity(0.35)).frame(width: 3)
                RichText(text: t, size: size, color: Z.muted, base: base)
            }
            .fixedSize(horizontal: false, vertical: true)
        case .table(let header, let rows):
            table(header, rows)
        case .rule:
            Divider().padding(.vertical, 4)
        }
    }

    /// MAIN-41a: `![](attachments/…)` у тексті — мініатюри 120 px під ним (клік — повний розмір), текст — без лінків.
    @ViewBuilder private func withImages(_ t: String, @ViewBuilder text: (String) -> RichText) -> some View {
        let dir = relativeDir
        let refs = Attachments.refs(in: t, from: dir)
        if refs.isEmpty {
            text(t)
        } else {
            VStack(alignment: .leading, spacing: 6) {
                let rest = Attachments.stripping(t, from: dir)
                if !rest.isEmpty { text(rest) }
                AttachmentGallery(refs: refs)
            }
        }
    }

    /// Папка документа від кореня бази («» — корінь, треди, tasks.md).
    private var relativeDir: String {
        guard let base else { return "" }
        let root = AppModel.shared.lebase.root.standardizedFileURL.path
        let p = base.standardizedFileURL.path
        guard p.hasPrefix(root) else { return "" }
        return String(p.dropFirst(root.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    private func table(_ header: [String], _ rows: [[String]]) -> some View {
        let cols = max(header.count, rows.map(\.count).max() ?? 0)
        func cell(_ r: [String], _ i: Int) -> String { i < r.count ? r[i] : "" }
        // У горизонтальному ScrollView ширина не обмежена, тож довгі колонки треба фіксувати явно,
        // інакше висота рядка рахується як для одного рядка тексту і клітинки налазять одна на одну.
        let wide: [Bool] = (0..<cols).map { i in ([header] + rows).map { cell($0, i).count }.max() ?? 0 > 48 }
        func sized(_ v: RichText, _ i: Int) -> some View {
            Group {
                if wide[i] { v.frame(width: 340, alignment: .leading) } else { v.fixedSize() }
            }
        }
        return ScrollView(.horizontal, showsIndicators: true) {
            Grid(alignment: .topLeading, horizontalSpacing: 14, verticalSpacing: 6) {
                GridRow {
                    ForEach(0..<cols, id: \.self) { i in
                        sized(RichText(text: cell(header, i), size: size - 2, base: base), i).fontWeight(.semibold)
                    }
                }
                Divider().gridCellUnsizedAxes(.horizontal)
                ForEach(Array(rows.enumerated()), id: \.offset) { _, r in
                    GridRow {
                        ForEach(0..<cols, id: \.self) { i in sized(RichText(text: cell(r, i), size: size - 2, base: base), i) }
                    }
                }
            }
            .padding(.vertical, 4)
        }
    }

    @ViewBuilder private func marker(_ m: MarkdownDoc.Marker) -> some View {
        switch m {
        case .bullet: Text("•").font(.z(size: size)).foregroundStyle(Z.muted)
        case .number(let n): Text("\(n).").font(.z(size: size - 1, design: .monospaced)).foregroundStyle(Z.muted)
        case .task(let done):
            Image(systemName: done ? "checkmark.square" : "square").font(.z(size: size - 2)).foregroundStyle(Z.muted)
        }
    }

    private func isDone(_ m: MarkdownDoc.Marker) -> Bool { if case .task(true) = m { return true } else { return false } }

    private func headingSize(_ level: Int) -> CGFloat {
        switch level {
        case 1: return size + 10
        case 2: return size + 4
        case 3: return size + 1
        default: return size
        }
    }
}

/// Куди веде клік по лінку в тексті: http(s)/mailto — у браузер; відносний шлях — від `base` (або кореня lebase):
/// .md відкривається у вікні перегляду, решта — системою.
@MainActor
enum LinkRouter {
    /// «У редакторі» (База, перегляд md): md і звичайні документи — програмою за замовчуванням, а файл, що запускається,
    /// лише у Finder, незнайомий — з підтвердженням: шлях могло дати посилання `lebase://base?path=` на будь-який файл бази.
    static func openInEditor(_ url: URL) {
        let real = url.resolvingSymlinksInPath()
        var dir: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: url.path, isDirectory: &dir)
        let inside = BasePath.relative(url, root: AppModel.shared.lebase.root).map { !$0.isEmpty } ?? false
        switch LinkOpenPolicy.decide(scheme: nil, ext: real.pathExtension, exists: exists, isDirectory: dir.boolValue,
                                     executable: exists && !dir.boolValue && FileManager.default.isExecutableFile(atPath: real.path), insideBase: inside) {
        case .markdown, .open, .system: NSWorkspace.shared.open(url)
        case .reveal(let runnable):
            LinkConfirm.reveal(url, runnable: runnable)
        case .askFile, .askScheme:
            LinkConfirm.file(url, detail: url.path, insideBase: inside)
        case .missing: AppModel.shared.showToast("Немає файлу: \(url.lastPathComponent)")
        }
    }

    static func open(_ url: URL, base: URL?) -> OpenURLAction.Result {
        // MAIN-02k (5): шлях у коді з відповіді в треді — файл у «Базі» з «‹ до треда».
        if url.scheme == ThreadFiles.linkScheme {
            let c = URLComponents(url: url, resolvingAgainstBaseURL: false)
            let model = AppModel.shared
            if let path = c?.path, !path.isEmpty, let id = c?.queryItems?.first(where: { $0.name == "thread" })?.value,
               let t = model.threads[id] ?? Threads.load(id: id, lebase: model.lebase.root) {
                ThreadReturn.shared.open(path, thread: t, index: Int(c?.queryItems?.first(where: { $0.name == "index" })?.value ?? "") ?? 0, model: model)
            }
            return .handled
        }
        // Веб, свої lebase:// і схеми з «Більше не питати» — системі; решту схем і файли — за LinkOpenPolicy (ST-22a, ST-22b).
        if let s = url.scheme?.lowercased(), s != "file" {
            switch LinkOpenPolicy.decide(scheme: s, ext: "", exists: false, isDirectory: false, executable: false, insideBase: false,
                                         trusted: LinkTrust.shared.set) {
            case .system: return .systemAction
            default:
                LinkConfirm.scheme(url, scheme: s)
                return .handled
            }
        }
        let root = base ?? AppModel.shared.lebase.root
        var rel = url.scheme == "file" ? url.path : url.relativeString
        if let hash = rel.firstIndex(of: "#") { rel = String(rel[..<hash]) }
        rel = rel.removingPercentEncoding ?? rel
        guard !rel.isEmpty else { return .handled }
        var target = (rel.hasPrefix("/") ? URL(fileURLWithPath: rel) : root.appendingPathComponent(rel)).standardizedFileURL
        let model = AppModel.shared
        // Агент написав шлях від папки треда («../projects/x.md») — пробуємо той самий шлях від кореня бази, якщо там файл є.
        if !FileManager.default.fileExists(atPath: target.path), let alt = BasePath.withoutLeadingUps(rel) {
            let u = model.lebase.root.appendingPathComponent(alt).standardizedFileURL
            if FileManager.default.fileExists(atPath: u.path), BasePath.relative(u, root: model.lebase.root)?.isEmpty == false { target = u }
        }
        let real = target.resolvingSymlinksInPath()
        let inBase = BasePath.relative(target, root: model.lebase.root)
        let inside = inBase.map { !$0.isEmpty } ?? false
        var dir: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: target.path, isDirectory: &dir)
        let executable = exists && !dir.boolValue && FileManager.default.isExecutableFile(atPath: real.path)
        switch LinkOpenPolicy.decide(scheme: nil, ext: real.pathExtension, exists: exists, isDirectory: dir.boolValue,
                                     executable: executable, insideBase: inside) {
        case .markdown where model.tab == .base && MainWindowController.shared.isKey && inside:
            // У «Базі» лінки ведуть усередині вкладки.
            model.openBase(inBase ?? "")
        case .markdown:
            DocViewerController.shared.open(target)
        case .open, .system:
            NSWorkspace.shared.open(target)
        case .reveal(let runnable):
            LinkConfirm.reveal(target, runnable: runnable)
        case .askFile, .askScheme:
            LinkConfirm.file(target, detail: inside ? (inBase ?? target.path) : target.path, insideBase: inside)
        case .missing:
            model.showToast("Немає файлу: \(rel)")
        }
        return .handled
    }
}
