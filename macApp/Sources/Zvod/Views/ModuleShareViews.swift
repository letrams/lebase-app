import AppKit
import SwiftUI
import ZvodCore

/// MOD-11d «Поділитися модулем цілком»: 1 вибір → 2 «що піде» з заглушками → 3 відгук з модулем (FB-01).
@MainActor
final class ModuleShareModel: ObservableObject {
    @Published var step = 1
    @Published var moduleId: String?
    @Published var files: [ModuleShare.File] = []
    @Published var included: Set<String> = []
    @Published var hits: [ModuleShare.Hit] = []
    /// Які знахідки замінюються заглушками (за `original`).
    @Published var replaced: Set<String> = []
    @Published var selectedFile: String?
    @Published var note = ""
    @Published var contact = UserDefaults.standard.string(forKey: "feedbackContact") ?? ""

    var manifest: ModuleManifest? { AppModel.shared.modules.compactMap(\.manifest).first { $0.id == moduleId } }
    var chosen: [ModuleShare.File] { files.filter { included.contains($0.path) } }
    var replacing: [ModuleShare.Hit] { hits.filter { replaced.contains($0.original) } }

    func load() {
        guard let m = manifest else { return }
        let app = AppModel.shared
        let folder = ModuleAPI.dir(app.lebase.root).appendingPathComponent(m.id)
        files = (try? ModuleShare.files(folder: folder)) ?? []
        included = Set(files.filter { !$0.isData }.map(\.path))
        let spheres = app.spheres.map(\.title)
        let sites = (app.config.jira?.sites ?? []).map(\.site)
        hits = ModuleShare.hits(files, people: ModuleShare.people(lebase: app.lebase.root), spheres: spheres, sites: sites)
        replaced = Set(hits.map(\.original))   // типово — усе замінюємо; людина може зняти
        selectedFile = files.first { f in !f.isData && hits.contains { $0.files.contains(f.path) } }?.path ?? files.first?.path
    }

    func send() {
        guard let m = manifest else { return }
        let c = FeedbackPayload.contact(contact)
        UserDefaults.standard.set(c, forKey: "feedbackContact")
        let text = "Модуль: \(m.name)" + (note.trimmed.isEmpty ? "" : "\n\n" + note.trimmed)
        DevSender.shared.sendFeedback(kind: .idea, text: text, source: "window",
                                      diagnostics: ModuleShare.bundle(m, files: chosen, replace: replacing),
                                      contact: c, png: nil, redacted: 0, toast: false)
        AppModel.shared.showToast(AppModel.shared.network.isOnline ? "Дякуємо — модуль у нас" : "Модуль збережено — відправлю, коли буде мережа")
    }
}

@MainActor
enum ModuleShareWindow {
    private static var window: NSWindow?

    static func show(module: String? = nil) {
        let st = ModuleShareModel()
        if let module { st.moduleId = module; st.load(); st.step = 2 }
        let host = NSHostingController(rootView: ModuleShareView(model: st) { close() }.environmentObject(AppModel.shared))
        let w = window ?? NSWindow(contentViewController: host)
        w.contentViewController = host
        w.styleMask = [.titled, .closable]
        w.title = "Поділитися модулем"
        w.isReleasedWhenClosed = false
        w.center()
        window = w
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
    }

    static func close() { window?.orderOut(nil) }
}

// MOD-11d
struct ModuleShareView: View {
    @ObservedObject var model: ModuleShareModel
    @EnvironmentObject var app: AppModel
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.z(size: 15, weight: .bold))
                    Text(subtitle).font(.z(size: 12)).foregroundStyle(Z.muted)
                }
                Spacer()
                Text("\(model.step) з 3").font(.z(size: 11)).foregroundStyle(Z.faint)
            }
            .padding(EdgeInsets(top: 16, leading: 18, bottom: 10, trailing: 18))
            Group {
                switch model.step {
                case 1: pick
                case 2: preview
                default: feedback
                }
            }
            .padding(.horizontal, 18)
            Spacer(minLength: 10)
            Rectangle().fill(Z.hairline).frame(height: 1)
            footer.padding(.horizontal, 18).padding(.vertical, 10)
        }
        .frame(width: model.step == 2 ? 760 : 480, height: model.step == 2 ? 560 : 440)
        .background(Z.window)
    }

    private var title: String {
        switch model.step {
        case 1: return "Поділитися модулем"
        case 2: return "Що піде · \(model.manifest?.name ?? "")"
        default: return "Відгук"
        }
    }

    private var subtitle: String {
        switch model.step {
        case 1: return "Свій модуль цілком — розробникам, щоб побачити, що люди роблять"
        case 2: return "Підсвітив схоже на приватне — заміни заглушкою або зніми файл"
        default: return DevSender.shared.configured ? " " : "Відгуки з цієї збірки не надсилаються"
        }
    }

    // 1 · вибір: свої модулі; шаблони з каталогу і з коробки — неактивні.
    private var pick: some View {
        let builtin = Set(BuiltinModules.all.map(\.id))
        let mods = app.modules.compactMap(\.manifest)
        return ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(mods, id: \.id) { m in
                    let own = ModuleShare.isOwn(m, builtinIds: builtin)
                    let sel = model.moduleId == m.id
                    Button { model.moduleId = m.id } label: {
                        HStack(spacing: 10) {
                            Image(systemName: m.icon ?? "puzzlepiece").frame(width: 26, height: 26).background(Z.raised, in: RoundedRectangle(cornerRadius: 7))
                            VStack(alignment: .leading, spacing: 1) {
                                Text(m.name).font(.z(size: 13, weight: .semibold))
                                Text(own ? "свій · " + (m.description ?? "модуль") : (builtin.contains(m.id) ? "з коробки" : "шаблон з каталогу") + " — вже є в нас")
                                    .font(.z(size: 11)).foregroundStyle(Z.faint).lineLimit(1)
                            }
                            Spacer()
                        }
                        .padding(.horizontal, 10).padding(.vertical, 7)
                        .background(sel ? Z.accent.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 9))
                        .overlay { if sel { RoundedRectangle(cornerRadius: 9).strokeBorder(Z.accent, lineWidth: 1.5) } }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).disabled(!own).opacity(own ? 1 : 0.45)
                }
                if mods.isEmpty { SHint("Модулів ще немає.") }
            }
        }
    }

    // 2 · «що піде»: файли з галочками, перегляд з підсвіткою, заглушки.
    private var preview: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(model.files) { f in
                            let on = model.included.contains(f.path)
                            let n = model.hits.filter { $0.files.contains(f.path) && model.replaced.contains($0.original) }.count
                            HStack(spacing: 6) {
                                Button { if on { model.included.remove(f.path) } else { model.included.insert(f.path) } } label: {
                                    Image(systemName: on ? "checkmark.square.fill" : "square").foregroundStyle(on ? Z.accentText : Z.faint)
                                }
                                .buttonStyle(.plain)
                                Button { model.selectedFile = f.path } label: {
                                    HStack {
                                        Text(f.path).font(.z(size: 11, design: .monospaced)).lineLimit(1)
                                        Spacer()
                                        if f.isData { Text("дані").font(.z(size: 10)).foregroundStyle(Z.yellow) }
                                        else if n > 0 { Text("\(n) \(n == 1 ? "місце" : (2...4).contains(n) ? "місця" : "місць")").font(.z(size: 10)).foregroundStyle(Z.yellow) }
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 6).padding(.vertical, 4)
                            .background(model.selectedFile == f.path ? Z.raised : .clear, in: RoundedRectangle(cornerRadius: 6))
                        }
                        Text("дані модуля — вимкнено за замовчуванням; ключі з Keychain не йдуть ніколи").font(.z(size: 11)).foregroundStyle(Z.faint)
                            .padding(.horizontal, 6).padding(.top, 4).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(width: 220)
                ScrollView {
                    Text(highlighted).font(.z(size: 11, design: .monospaced)).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(10)
                }
                .background(Z.surface, in: RoundedRectangle(cornerRadius: 10)).overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Z.hairline))
            }
            if model.hits.isEmpty {
                SHint("Нічого схожого на приватне не знайшов: імена людей з бази, назви сфер, сайти Jira, пошта, канали.")
            } else {
                FlowRow {
                    Text("Схоже на приватне:").font(.z(size: 12)).foregroundStyle(Z.muted)
                    ForEach(model.hits) { h in
                        let on = model.replaced.contains(h.original)
                        Button { if on { model.replaced.remove(h.original) } else { model.replaced.insert(h.original) } } label: {
                            (Text(h.original) + Text(on ? " → " : "") + Text(on ? h.placeholder : "").bold())
                                .font(.z(size: 12)).foregroundStyle(on ? Z.yellow : Z.muted).strikethrough(false)
                                .padding(.horizontal, 9).frame(height: 24)
                                .background((on ? Z.yellow : Z.raised).opacity(on ? 0.12 : 1), in: Capsule())
                        }
                        .buttonStyle(.plain).help(on ? "Клік — лишити як є" : "Клік — замінити заглушкою")
                    }
                    Button("Замінити всі") { model.replaced = Set(model.hits.map(\.original)) }.buttonStyle(PillButtonStyle(height: 26))
                }
            }
        }
    }

    /// Вибраний файл: знахідки підсвічені (заміна — уже з заглушкою).
    private var highlighted: AttributedString {
        guard let f = model.files.first(where: { $0.path == model.selectedFile }) else { return AttributedString("Вибери файл ліворуч") }
        var s = AttributedString(ModuleShare.scrub(f.text, model.replacing))
        for h in model.hits {
            let needle = model.replaced.contains(h.original) ? h.placeholder : h.original
            var from = s.startIndex
            while from < s.endIndex, let r = s[from...].range(of: needle) {
                s[r].backgroundColor = Z.yellow.opacity(0.22)
                from = r.upperBound
            }
        }
        return s
    }

    // 3 · відгук з модулем.
    private var feedback: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("Тема").font(.z(size: 12)).foregroundStyle(Z.muted).frame(width: 60, alignment: .leading)
                Text("Модуль: \(model.manifest?.name ?? "")").font(.z(size: 12, weight: .semibold))
            }
            TextField("", text: $model.note, prompt: Text("Що в ньому цікавого? (необовʼязково) — напр. «тягну спринт з Jira і рахую, хто що блокує»"), axis: .vertical)
                .textFieldStyle(ZFieldStyle()).lineLimit(3...5)
            HStack(spacing: 8) {
                Image(systemName: "paperclip").foregroundStyle(Z.faint)
                Text("\(model.manifest?.id ?? "module").lebase-module").font(.z(size: 11, design: .monospaced))
                Text("\(ModuleShare.size(model.chosen)) · \(model.replacing.count) \(model.replacing.count == 1 ? "заміна" : (2...4).contains(model.replacing.count) ? "заміни" : "замін") · без ключів")
                    .font(.z(size: 12)).foregroundStyle(Z.muted)
                Spacer()
                LinkButton(title: "Переглянути") { model.step = 2 }.fixedSize()
            }
            .padding(.horizontal, 10).padding(.vertical, 7).background(Z.raised, in: RoundedRectangle(cornerRadius: 9))
            HStack(spacing: 8) {
                Text("Контакт").font(.z(size: 12)).foregroundStyle(Z.muted).frame(width: 60, alignment: .leading)
                TextField("", text: $model.contact, prompt: Text("@нік у Telegram або пошта — щоб відповісти (необовʼязково)")).textFieldStyle(ZFieldStyle())
            }
            SHint("Технічні дані аппки не додаються — лише файли модуля, як у перегляді.")
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            if model.step > 1 { LinkButton(title: "Назад") { model.step -= 1 }.fixedSize() }
            Spacer()
            if model.step == 2 { Text("\(ModuleShare.size(model.chosen)) · \(model.chosen.count) файли").font(.z(size: 11)).foregroundStyle(Z.faint) }
            if model.step == 1 { Button("Скасувати", action: close).buttonStyle(PillButtonStyle(height: 28)) }
            switch model.step {
            case 1:
                Button("Далі") { model.load(); model.step = 2 }.buttonStyle(PillButtonStyle(primary: true, height: 28)).disabled(model.moduleId == nil)
            case 2:
                Button("Далі") { model.step = 3 }.buttonStyle(PillButtonStyle(primary: true, height: 28)).disabled(model.chosen.isEmpty)
            default:
                Button("Надіслати") { model.send(); close() }.buttonStyle(PillButtonStyle(primary: true, height: 28))
                    .disabled(!DevSender.shared.configured || model.chosen.isEmpty).keyboardShortcut(.defaultAction)
            }
        }
    }
}
