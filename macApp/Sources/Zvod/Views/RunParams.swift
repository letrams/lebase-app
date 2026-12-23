import SwiftUI
import ZvodCore

/// Файли з бази, прикріплені до повідомлення агенту: вибір у NSOpenPanel і дописування до тексту.
enum BaseFiles {
    /// Відносні шляхи в lebase; поза базою — абсолютні.
    @MainActor static func pick(root: URL) -> [String] {
        let p = NSOpenPanel()
        p.directoryURL = root
        p.allowsMultipleSelection = true
        p.canChooseDirectories = true
        p.prompt = "Додати"
        guard p.runModal() == .OK else { return [] }
        let base = root.standardizedFileURL.path + "/"
        return p.urls.map { u in
            let path = u.standardizedFileURL.path
            return path.hasPrefix(base) ? String(path.dropFirst(base.count)) : path
        }
    }

    /// Повідомлення агенту + перелік файлів, які треба прочитати спершу.
    static func message(_ text: String, files: [String]) -> String {
        guard !files.isEmpty else { return text }
        return text + "\n\nФайли з бази для контексту (прочитай їх спершу): " + files.joined(separator: ", ")
    }
}

/// Поповер «Параметри» перед запуском (дизайн v2, ⌥Space з параметрами): проєкт, модель, що агент може, зовнішні дії,
/// автосинк, «думати довше», файли з бази. Права, модель і перемикачі — налаштування всіх запусків (`AgentRunner`),
/// проєкт і файли — лише цього повідомлення.
struct RunParamsPopover: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var agent: AgentRunner
    var project: Binding<ProjectCode>?
    @Binding var files: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let project {
                row("Проєкт") {
                    menu(project.wrappedValue.code) {
                        ForEach(model.selectableProjects) { p in Button(p.code) { project.wrappedValue = p } }
                    }
                }
            }
            row("Модель") {
                menu(agent.modelTitle) {
                    ForEach(AgentRunner.models, id: \.alias) { m in
                        Button(m.alias == agent.model ? "✓ \(m.title)" : m.title) { agent.model = m.alias }
                    }
                }
            }
            row("Агент може", help: agent.access.help) {
                menu(agent.access.title) {
                    ForEach(AgentAccess.allCases) { a in Button(a == agent.access ? "✓ \(a.title)" : a.title) { agent.access = a } }
                }
            }
            row("Зовнішні дії (Jira, Slack)", help: "Через системний промпт; збір це не обмежує — він лише читає джерела") {
                menu(agent.external.title) {
                    ForEach(AgentExternal.visible) { e in Button(e == agent.external ? "✓ \(e.title)" : e.title) { agent.external = e } }
                }
            }
            row("Автосинк після запуску", help: "Зберігаю після кожного ходу; вимкнено — «чекає збереження»") {
                Toggle("", isOn: $agent.agentAutocommit).toggleStyle(.switch).labelsHidden().controlSize(.small)
            }
            row("Думати довше", help: "--effort xhigh") {
                Toggle("", isOn: $agent.thinkLonger).toggleStyle(.switch).labelsHidden().controlSize(.small)
            }
            Button {
                for f in BaseFiles.pick(root: model.lebase.root) where !files.contains(f) { files.append(f) }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "doc.badge.plus").foregroundStyle(Z.muted)
                    Text("Додати файли з бази…")
                    Spacer()
                }
                .font(.z(size: 13)).frame(height: 36).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if !files.isEmpty {
                FileChips(files: $files).padding(.vertical, 8)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 6)
        .frame(width: 360)
        .background(Z.popover)
        .tint(Z.accent)
    }

    private func row<C: View>(_ title: String, help: String? = nil, @ViewBuilder _ control: () -> C) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text(title).font(.z(size: 13)).foregroundStyle(Z.text2)
                Spacer()
                control()
            }
            .frame(height: 38)
            .help(help ?? "")
            Divider().overlay(Z.hairline)
        }
    }

    private func menu<C: View>(_ title: String, @ViewBuilder _ items: () -> C) -> some View {
        Menu { items() } label: {
            HStack(spacing: 6) {
                Text(title)
                Image(systemName: "chevron.down").font(.z(size: 9, weight: .semibold)).foregroundStyle(Z.faint)
            }
            .font(.z(size: 12)).foregroundStyle(Z.text)
            .padding(.horizontal, 10).frame(height: 26)
            .background(Z.raised, in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
    }
}

/// Чипи прикріплених файлів із хрестиком.
struct FileChips: View {
    @Binding var files: [String]
    var body: some View {
        FlowRow {
            ForEach(files, id: \.self) { f in
                HStack(spacing: 4) {
                    Text(short(f)).lineLimit(1)
                    Button { files.removeAll { $0 == f } } label: { Image(systemName: "xmark").font(.z(size: 9, weight: .semibold)) }
                        .buttonStyle(.plain).foregroundStyle(Z.faint).accessibilityLabel("Прибрати \(f)")
                }
                .font(Z.mono).foregroundStyle(Z.text2)
                .padding(.leading, 8).padding(.trailing, 6).frame(height: 24)
                .background(Z.raised, in: RoundedRectangle(cornerRadius: 6))
                .help(f)
            }
        }
    }

    private func short(_ f: String) -> String {
        guard f.count > 34 else { return f }
        let parts = f.split(separator: "/")
        guard parts.count > 1 else { return "…" + f.suffix(32) }
        return parts.first! + "/…" + String(parts.last!.suffix(26))
    }
}

/// Чип «Параметри» з поповером.
struct ParamsChip: View {
    @EnvironmentObject var model: AppModel
    var project: Binding<ProjectCode>?
    @Binding var files: [String]
    @StateObject private var open = Flag()

    var body: some View {
        Button { open.on.toggle() } label: {
            ComposerChip(icon: "slider.horizontal.3", title: files.isEmpty ? "Параметри" : "Параметри · \(files.count)", selected: open.on, menu: true)
        }
        .buttonStyle(.plain)
        .help("Права, зовнішні дії, автосинк, файли з бази в контекст")
        .popover(isPresented: $open.on, arrowEdge: .top) {
            RunParamsPopover(agent: model.agent, project: project, files: $files).environmentObject(model)
        }
    }
}
