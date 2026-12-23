import SwiftUI
import AppKit

/// Токени кіту Lebase (сторінка «Бренд Lebase» → «7. Кіт — основи»; світла — нотатка «Світла тема — для розробки»).
/// Темний графіт, один акцент. Світла тема — ті самі ролі з іншими значеннями: кольори динамічні за appearance.
enum Z {
    // Поверхні
    static let window = dyn(dark: 0x141519, light: 0xF7F7F5)
    static let sidebar = dyn(dark: 0x1B1C21, light: 0xEFEFEC)
    static let surface = dyn(dark: 0x202127, light: 0xFFFFFF)
    static let raised = dyn(dark: 0x2A2C33, light: 0xF1F1EE)
    static let popover = dyn(dark: 0x24262D, light: 0xFFFFFF)
    static let track = dyn(dark: 0x3A3D46, light: 0xC9CBD1)

    // Текст
    static let text = dyn(dark: 0xECEDEF, light: 0x16181D)
    static let text2 = dyn(dark: 0xC9CCD3, light: 0x2E3036)
    static let muted = dyn(dark: 0xA3A8B3, light: 0x5E6470)
    static let faint = dyn(dark: 0x90959D, light: 0x676D77)

    // Лінії
    static let line = dyn(dark: 0xFFFFFF, alphaDark: 0.14, light: 0x000000, alphaLight: 0.12)
    static let hairline = dyn(dark: 0xFFFFFF, alphaDark: 0.08, light: 0x000000, alphaLight: 0.08)

    // Акцент і статуси
    static let accent = Color(hex: 0xFF7A45)
    /// Текст/іконка акцентом на темному тлі (світліший відтінок, контраст 4.5:1).
    static let accentText = dyn(dark: 0xFF9C73, light: 0xBA481B)
    static let onAccent = Color(hex: 0x1A0E08)
    static let blue = dyn(dark: 0x7AA7FF, light: 0x2266DE)
    static let green = dyn(dark: 0x4ADE80, light: 0x117D39)
    static let yellow = dyn(dark: 0xFBBF24, light: 0x946219)
    static let red = dyn(dark: 0xF87171, light: 0xD32222)
    /// Бейдж «запуск» у списку розмов (MAIN-04d) — колір палітри сфер.
    static let purple = dyn(dark: 0xC08CF0, light: 0x7A3FC0)
    /// Заглиблене тло живого ходу (MAIN-04d «Хід 4 · 0:38»), темніше за вікно.
    static let well = dyn(dark: 0x0F1013, light: 0xEAEAE6)

    // Радіуси
    static let r = 10.0
    static let rCard = 14.0

    static let mono = Font.z(size: 11, design: .monospaced)

    private static func dyn(dark: UInt32, alphaDark: CGFloat = 1, light: UInt32, alphaLight: CGFloat = 1) -> Color {
        Color(nsColor: NSColor(name: nil) { ap in
            ap.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(hex: dark, alpha: alphaDark) : NSColor(hex: light, alpha: alphaLight)
        })
    }
}

/// Тема аппки: типово темна (дизайн v2 намальовано в темній), можна світлу або як у системі.
enum AppTheme: String, CaseIterable, Identifiable {
    case system, dark, light
    var id: String { rawValue }
    var title: String {
        switch self { case .dark: return "темна"; case .light: return "світла"; case .system: return "системна" }
    }
    static var current: AppTheme {
        get { AppTheme(rawValue: UserDefaults.standard.string(forKey: "appTheme") ?? "") ?? .dark }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "appTheme"); apply() }
    }
    static func apply() {
        switch current {
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .system: NSApp.appearance = nil
        }
    }
}

extension NSColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }
}

extension Color {
    init(hex: UInt32, alpha: Double = 1) { self.init(nsColor: NSColor(hex: hex, alpha: alpha)) }
}

/// Картка-поверхня v2: #202127, радіус 14, без рамки.
struct SurfaceBG: ViewModifier {
    var radius = Z.rCard
    var fill = Z.surface
    func body(content: Content) -> some View {
        content.background(fill, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

extension View {
    func surface(_ radius: Double = Z.rCard, fill: Color = Z.surface) -> some View { modifier(SurfaceBG(radius: radius, fill: fill)) }
}

/// Кнопка-пігулка: основна (акцент) або другорядна (рамка).
struct PillButtonStyle: ButtonStyle {
    var primary = false
    var height: CGFloat = 28
    /// Червона — лише видалення і скидання (`ST-22`).
    var danger = false
    func makeBody(configuration: Configuration) -> some View {
        let fill = danger ? Z.red : primary ? Z.accent : Color.clear
        return configuration.label
            .font(.z(size: 12, weight: primary || danger ? .semibold : .medium))
            .padding(.horizontal, 12).frame(height: height)
            .foregroundStyle(danger ? Color(hex: 0x1A0B0B) : primary ? Z.onAccent : Z.text)
            .background(fill, in: Capsule())
            .overlay(Capsule().strokeBorder(danger ? Color.clear : primary ? Z.accent.opacity(0.45) : Z.line))
            .opacity(configuration.isPressed ? 0.75 : 1)
            .modifier(DisabledDim())
            .contentShape(Capsule())
            .zFocusRing(Capsule())   // ST-21
    }
}

/// Вимкнена кнопка — приглушена (30.11: власний ButtonStyle сам цього не робить, і вимкнене «Далі» виглядало активним).
private struct DisabledDim: ViewModifier {
    @Environment(\.isEnabled) private var enabled
    func body(content: Content) -> some View { content.opacity(enabled ? 1 : 0.4) }
}

/// Квадратна іконка-кнопка в шапці (30×30, радіус 8).
struct IconButtonStyle: ButtonStyle {
    var active = false
    /// Сторона квадрата; 28 — «Вийти з повного екрана» (MAIN-31).
    var size: CGFloat = 30
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.z(size: 14))
            .foregroundStyle(active ? Z.accentText : Z.muted)
            .frame(width: size, height: size)
            .background(configuration.isPressed ? Z.raised : .clear, in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
            .zFocusRing(RoundedRectangle(cornerRadius: 8))   // ST-21
    }
}

/// Поле вводу v2: поверхня, радіус 8 (BR-07), тонка рамка.
struct ZFieldStyle: TextFieldStyle {
    /// Рамка стану: акцент — перевіряю, червона — не підходить (SET-06b); nil — звичайна.
    var border: Color? = nil
    /// SF Symbol ліворуч у полі (ключ у полі API-ключа).
    var icon: String? = nil
    var font: Font = .z(size: 13)

    func _body(configuration: TextField<Self._Label>) -> some View {
        HStack(spacing: 8) {
            if let icon { Image(systemName: icon).font(.z(size: 12)).foregroundStyle(Z.faint) }
            configuration.textFieldStyle(.plain).font(font)
        }
        .padding(.horizontal, 10).frame(minHeight: 30)
        .background(Z.surface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(border ?? Z.line))
    }
}

// MARK: - Шрифти (кіт Lebase: Inter для інтерфейсу, JetBrains Mono — клавіші, шляхи, логи)

extension Font {
    /// Замість `.system(size:)`: Inter / JetBrains Mono з бандла (`Support/Fonts`, OFL); без бандла — системний.
    static func z(size: CGFloat, weight: Font.Weight = .regular, design: Font.Design = .default) -> Font {
        guard ZFonts.registered else { return .system(size: size, weight: weight, design: design) }
        switch design {
        case .monospaced: return .custom("JetBrains Mono", fixedSize: size).weight(weight)
        case .rounded: return .system(size: size, weight: weight, design: .rounded)
        default: return .custom("Inter", fixedSize: size).weight(weight)
        }
    }
}

enum ZFonts {
    nonisolated(unsafe) static var registered = false

    /// Реєструє шрифти з Contents/Resources/Fonts для процесу (до першого рендеру).
    static func register() {
        guard let dir = Bundle.main.resourceURL?.appendingPathComponent("Fonts"),
              let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return }
        let ttf = files.filter { $0.pathExtension == "ttf" }
        guard !ttf.isEmpty else { return }
        CTFontManagerRegisterFontURLs(ttf as CFArray, .process, true, nil)
        registered = NSFont(name: "Inter", size: 12) != nil || NSFontManager.shared.availableMembers(ofFontFamily: "Inter") != nil
    }
}
