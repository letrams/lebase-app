import SwiftUI
import ZvodCore

// MOD-21a / MOD-22 · Чип «від модуля «<назва>»» над заголовком діалогу: видно, що питає модуль, а не аппка.
// Іконка — іконка модуля; імпортований — « · імпорт» жовтим.
struct ModuleFromChip: View {
    let name: String
    var icon: String?
    var imported = false

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: icon ?? "puzzlepiece").font(.z(size: 10, weight: .semibold)).foregroundStyle(Z.accentText)
            Text("від модуля «\(name)»").foregroundStyle(Z.text2)
            if imported { Text("· імпорт").fontWeight(.bold).foregroundStyle(Z.yellow) }
        }
        .font(.z(size: 11, weight: .semibold))
        .lineLimit(1)
        .padding(.leading, 6).padding(.trailing, 9)
        .frame(height: 24)
        .background(Capsule().fill(Z.raised))
        .overlay(Capsule().strokeBorder(Z.line))
        .accessibilityElement(children: .combine)
    }
}

/// Спільна рамка діалогів модуля: чип, знак із заголовком в один рядок, пояснення, вміст, «Скасувати» (типова, ↵ і Esc) / дія.
private struct ModuleAskFrame<Content: View>: View {
    let chip: ModuleFromChip
    let title: String
    let message: String
    let confirm: String
    let cancel: () -> Void
    let done: () -> Void
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            chip
            HStack(spacing: 12) {
                LebaseMark(size: 40)
                Text(title).font(.z(size: 14, weight: .bold)).fixedSize(horizontal: false, vertical: true)
            }
            Text(message).font(.z(size: 12)).foregroundStyle(Z.muted).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
            content()
            HStack(spacing: 8) {
                Spacer()
                Button("Скасувати", action: cancel)
                    .buttonStyle(PillButtonStyle())
                    .keyboardShortcut(.defaultAction)
                Button(confirm, action: done)
                    .buttonStyle(PillButtonStyle(primary: true))
            }
            .padding(.top, 4)
        }
        .padding(20)
        .frame(width: 380, alignment: .leading)
        .background(Z.window)
        .foregroundStyle(Z.text)
        .onExitCommand(perform: cancel)   // Esc
    }
}

/// Стан діалогу MOD-21a: розгорнутий текст і галочка «Не питати».
final class ModuleAgentAskState: ObservableObject {
    @Published var expanded = false
    @Published var trust = false
}

// MOD-21a · Модуль просить агента: дослівний текст задачі (3 рядки + «Показати все» → 180 pt з прокруткою),
// «Не питати для «<назва>»» — лише модулю, створеному в базі; імпортованому — «питаю щоразу».
struct ModuleAgentAskDialog: View {
    let request: ModuleAgentRequest
    let cancel: () -> Void
    let done: (_ trust: Bool) -> Void
    @StateObject private var ui = ModuleAgentAskState()

    var body: some View {
        let task: (Bool, String?) = { if case .task(let s) = request.purpose { return (true, s) } else { return (false, nil) } }()
        ModuleAskFrame(chip: ModuleFromChip(name: request.module, icon: request.icon, imported: request.imported),
                       title: task.0 ? ModuleAgentAsk.proposeTitle : ModuleAgentAsk.title,
                       message: task.0 ? ModuleAgentAsk.proposeMessage(sphere: task.1) : ModuleAgentAsk.message,
                       confirm: task.0 ? ModuleAgentAsk.proposeConfirm : ModuleAgentAsk.confirm,
                       cancel: cancel, done: { done(request.canTrust && ui.trust) }) {
            taskText
            if !ui.expanded, ModuleAgentAsk.isLong(request.text) {
                LinkButton(title: ModuleAgentAsk.showAll(request.text)) { withAnimation(Motion.appear()) { ui.expanded = true } }
            }
            if request.canTrust {
                Toggle(isOn: $ui.trust) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(ModuleAgentAsk.trustOption(module: request.module)).font(.z(size: 12)).foregroundStyle(Z.text)
                        Text(ModuleAgentAsk.trustHint).font(.z(size: 11)).foregroundStyle(Z.faint)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .toggleStyle(.checkbox)
            } else if case .agent = request.purpose {
                Text(ModuleAgentAsk.importedNote).font(.z(size: 11)).foregroundStyle(Z.faint)
            }
        }
    }

    @ViewBuilder private var taskText: some View {
        let text = Text(request.text).font(.z(size: 11, design: .monospaced)).foregroundStyle(Z.text2).lineSpacing(2)
            .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
        Group {
            if ui.expanded {
                ScrollView { text.padding(10) }.frame(maxHeight: 180).fixedSize(horizontal: false, vertical: true)
            } else {
                text.lineLimit(3).padding(10)
            }
        }
        .surface()
    }
}

// MOD-22 · Модуль відкриває сайт поза своїм `network` (повна адреса, параметри після «?» — жовтим) або пише лист
// (кому / тема / текст замість сирого mailto:). Довіри немає: адреса щоразу інша.
struct ModuleLinkAskDialog: View {
    let module: String
    var icon: String?
    var imported = false
    let url: URL
    /// `ModuleLinkPolicy.Action.ask` — домен або «лист».
    let target: String
    let cancel: () -> Void
    let done: () -> Void

    var body: some View {
        let mail = MailtoDraft.parse(url)
        ModuleAskFrame(chip: ModuleFromChip(name: module, icon: icon, imported: imported),
                       title: ModuleLinkPolicy.title(mail == nil ? target : "лист"),
                       message: mail == nil ? ModuleLinkPolicy.message(module: module) : ModuleLinkPolicy.mailMessage,
                       confirm: ModuleLinkPolicy.confirm(mail == nil ? target : "лист"), cancel: cancel, done: done) {
            if let mail { mailFields(mail) } else { address }
        }
    }

    private var address: some View {
        let parts = ModuleLinkPolicy.split(url.absoluteString)
        var line = Text(parts.base).foregroundColor(Z.text2)
        if let p = parts.params { line = line + Text(p).foregroundColor(Z.yellow) }
        return VStack(alignment: .leading, spacing: 8) {
            line.font(.z(size: 11, design: .monospaced)).lineSpacing(2).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading).padding(10).surface()
            if parts.params != nil {
                Text(ModuleLinkPolicy.queryNote).font(.z(size: 11)).foregroundStyle(Z.faint)
            }
        }
    }

    private func mailFields(_ m: MailtoDraft) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            field("Кому", m.to.isEmpty ? "—" : m.to, lines: 2)
            if !m.cc.isEmpty { field("Копія", m.cc, lines: 2) }
            if !m.subject.isEmpty { field("Тема", m.subject, lines: 2) }
            if !m.body.isEmpty { field("Текст", m.body, lines: 2) }
        }
        .font(.z(size: 12))
        .frame(maxWidth: .infinity, alignment: .leading).padding(10).surface()
    }

    private func field(_ label: String, _ value: String, lines: Int) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label).foregroundStyle(Z.faint).frame(width: 48, alignment: .leading)
            Text(value).foregroundStyle(Z.text2).lineLimit(lines).truncationMode(.tail).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
