import SwiftUI
import ZvodCore

// ST-03 — порожній стан: заголовок, одне речення, одна кнопка (errors-empty.md, «Порожні стани»).
// Замінює список повністю; кнопка — `PillButtonStyle`, не акцентна, якщо на екрані є інша головна дія.
struct EmptyStateView: View {
    let title: String
    let text: String
    var button: String? = nil
    var primary = false
    var compact = false
    /// Esc натискає кнопку («Скинути фільтри (Esc)» на ST-03).
    var escape = false
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.z(size: compact ? 13 : 15, weight: .semibold)).foregroundStyle(Z.text)
            Text(text).font(.z(size: compact ? 12 : 13)).foregroundStyle(Z.muted).fixedSize(horizontal: false, vertical: true)
            if let button, let action {
                Button(button, action: action).buttonStyle(PillButtonStyle(primary: primary))
                    .keyboardShortcut(escape ? KeyboardShortcut(.escape, modifiers: []) : nil)
                    .help(escape ? "Esc" : "")
                    .padding(.top, 4)
            }
        }
        .padding(compact ? 12 : 16)
        .frame(maxWidth: compact ? .infinity : 420, alignment: .leading)
    }
}
