import SwiftUI
import ZvodCore

// Імпортований модуль: завдання автора дослівно (MOD-11c, MOD-06c) і аркуш «Увімкнути синк агентом?».

/// Завдання агенту від автора модуля — моноширинним блоком, `lines` рядків + «Показати все» (як у MOD-21a).
/// `footer` — підпис перед «Показати все» в одному рядку («завдання від автора модуля · щодня»); nil — посилання окремо.
struct ModuleTaskText: View {
    let text: String
    var lines = 3
    var footer: String? = nil
    @StateObject private var expanded = Flag()

    /// Чи вміщається текст у `lines` рядків — грубо, без вимірювання: рядки і довжина (≈ 52 знаки моно 11 на рядок).
    private var long: Bool {
        let parts = text.split(separator: "\n", omittingEmptySubsequences: false)
        let rows = parts.reduce(0) { $0 + max(1, Int(ceil(Double($1.count) / 52))) }
        return rows > lines
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(text).font(.z(size: 11, design: .monospaced)).foregroundStyle(Z.text2).lineSpacing(2)
                .lineLimit(expanded.on ? nil : lines)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(Z.well, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Z.hairline))
            if footer != nil || long {
                HStack(spacing: 4) {
                    if let footer { Text(footer + (long ? " ·" : "")).font(.z(size: 11)).foregroundStyle(Z.faint) }
                    if long { LinkButton(title: expanded.on ? "Згорнути" : "Показати все") { expanded.on.toggle() } }
                }
            }
        }
    }
}

// MOD-06c
/// «Увімкнути синк агентом?» — перед увімкненням синку агентом імпортованого модуля: завдання автора дослівно.
/// «Скасувати» типова (ST-22).
struct EnableAgentSyncDialog: View {
    let module: String
    var icon: String? = nil
    let task: String
    let every: String?
    let cancel: () -> Void
    let done: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ModuleFromChip(name: module, icon: icon, imported: true)   // спільний чип MOD-21a / MOD-22
            HStack(spacing: 12) {
                LebaseMark(size: 40)
                Text("Увімкнути синк агентом?").font(.z(size: 14, weight: .bold)).fixedSize(horizontal: false, vertical: true)
            }
            Text(ModuleScriptGate.enableAgentSyncMessage(every: every))
                .font(.z(size: 12)).foregroundStyle(Z.muted).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
            ModuleTaskText(text: task, lines: 4)
            HStack(spacing: 8) {
                Spacer()
                Button("Скасувати", action: cancel).buttonStyle(PillButtonStyle()).keyboardShortcut(.defaultAction)
                Button("Увімкнути", action: done).buttonStyle(PillButtonStyle(primary: true))
            }
            .padding(.top, 4)
        }
        .padding(20)
        .frame(width: 380, alignment: .leading)
        .background(Z.window)
        .foregroundStyle(Z.text)
        .onExitCommand(perform: cancel)
    }
}
