import AppKit
import SwiftUI

/// ST-22 · Підтвердження незворотної дії: знак, заголовок, пояснення, за потреби одна опція-галочка, кнопки.
/// Esc і ↵ — «Скасувати» (безпечна дія за замовчуванням); червона кнопка — лише видалення і скидання.
/// Окремий лист, бо в системний `.alert` галочку не покласти.
struct ConfirmDialog: View {
    let title: String
    let message: String
    /// Текст опції («видалити і дані модуля (english/, 184 записи)»); nil — опції немає.
    var option: String? = nil
    /// Дослівний текст, про який питаємо (задача від модуля, MOD-21) — моноширинним блоком з прокруткою; nil — немає.
    var detail: String? = nil
    /// Підпис під опцією дрібним («зняти — Налаштування → Загальне → Приватність», ST-22b).
    var optionHint: String? = nil
    /// Іконка поруч із заголовком (програма, що відкриє посилання, ST-22b); nil — знак Lebase над заголовком, як було.
    var icon: ConfirmIcon? = nil
    /// Жовтий рядок над кнопками («… — завжди з питанням», ST-22b).
    var note: String? = nil
    let confirm: String
    var danger = true
    let cancel: () -> Void
    let done: (_ option: Bool) -> Void
    @StateObject private var opt = Flag()

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let icon {
                HStack(spacing: 12) {
                    switch icon {
                    case .app(let image): Image(nsImage: image).resizable().frame(width: 40, height: 40)
                    case .mark: LebaseMark(size: 40)
                    }
                    Text(title).font(.z(size: 14, weight: .bold)).fixedSize(horizontal: false, vertical: true)
                }
            } else {
                LebaseMark(size: 40)
                Text(title).font(.z(size: 14, weight: .bold)).fixedSize(horizontal: false, vertical: true)
            }
            Text(message).font(.z(size: 12)).foregroundStyle(Z.muted).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
            if let detail {
                ScrollView {
                    Text(detail).font(.z(size: 11, design: .monospaced)).foregroundStyle(Z.text2).lineSpacing(2)
                        .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(10)
                }
                .frame(maxHeight: 180).fixedSize(horizontal: false, vertical: true)
                .surface()
            }
            if let option {
                Toggle(isOn: $opt.on) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(option).font(.z(size: 12)).foregroundStyle(optionHint == nil ? Z.text2 : Z.text)
                        if let optionHint { Text(optionHint).font(.z(size: 11)).foregroundStyle(Z.faint) }
                    }
                }
                .toggleStyle(.checkbox)
            }
            if let note {
                Text(note).font(.z(size: 11)).foregroundStyle(Z.yellow).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                Spacer()
                Button("Скасувати", action: cancel)
                    .buttonStyle(PillButtonStyle())
                    .keyboardShortcut(.defaultAction)
                Button(confirm) { done(opt.on) }
                    .buttonStyle(PillButtonStyle(primary: !danger, danger: danger))
            }
            .padding(.top, 6)
        }
        .padding(20)
        .frame(width: 360, alignment: .leading)
        .background(Z.window)
        .foregroundStyle(Z.text)
        .onExitCommand(perform: cancel)   // Esc
    }
}

/// Що показати поруч із заголовком `ConfirmDialog`: іконку програми (40 pt) або знак Lebase, коли програму не знайшли.
enum ConfirmIcon {
    case app(NSImage)
    case mark
}
