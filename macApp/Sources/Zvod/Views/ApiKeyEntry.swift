import SwiftUI
import ZvodCore

/// Перевірка API-ключа Anthropic запитом `GET /v1/models` (`AnthropicKey` у ядрі). Ключ — лише в заголовку; не логуємо.
enum AnthropicKeyVerifier {
    static func verify(_ key: String) async -> AnthropicKey.Check {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.urlCache = nil
        cfg.httpCookieStorage = nil
        let session = URLSession(configuration: cfg)
        defer { session.finishTasksAndInvalidate() }
        do {
            let (data, resp) = try await session.data(for: AnthropicKey.request(key: key))
            return AnthropicKey.classify(status: (resp as? HTTPURLResponse)?.statusCode ?? 0, body: data)
        } catch {
            return AnthropicKey.classify(error: error)
        }
    }

    static let keychainLabel = "Lebase · API-ключ Anthropic"

    /// Зберегти перевірений ключ у Keychain і перейти на нього; пауза «ключ не приймається» знімається.
    @MainActor static func save(_ key: String) -> Bool {
        do { try Secrets.set(source: "anthropic", value: key.trimmed, label: keychainLabel) } catch { return false }
        ApiKeySuffix.store(key)
        let agent = AppModel.shared.agent
        agent.useApiKey = true
        if agent.limit == .apiKey || agent.limit == .auth { agent.resumeNow() }
        return true
    }

    /// «Прибрати»: ключ з Keychain геть, агент — на «Мій Claude».
    @MainActor static func remove() {
        Secrets.list().filter { $0.source == "anthropic" }.forEach(Secrets.delete)
        ApiKeySuffix.clear()
        let agent = AppModel.shared.agent
        agent.useApiKey = false
        if agent.limit == .apiKey { agent.resumeNow() }
        AppModel.shared.objectWillChange.send()
    }
}

/// Останні 4 символи збереженого ключа — єдине, що видно після збереження (SET-06b, OUT-02b «···7Kq2»).
/// Тримаємо в UserDefaults, щоб не читати Keychain на кожен рендер; ключі, збережені раніше, — один раз з Keychain.
enum ApiKeySuffix {
    private static let key = "anthropicKeySuffix"

    @MainActor static var current: String? {
        if let s = UserDefaults.standard.string(forKey: key), !s.isEmpty { return s }
        guard let k = Secrets.value(source: "anthropic") else { return nil }
        let s = AnthropicKey.suffix(k)
        UserDefaults.standard.set(s, forKey: key)
        return s
    }

    static func store(_ apiKey: String) { UserDefaults.standard.set(AnthropicKey.suffix(apiKey), forKey: key) }
    static func clear() { UserDefaults.standard.removeObject(forKey: key) }
}

@MainActor
final class ApiKeyEntryState: ObservableObject {
    @Published var text = ""
    @Published var checking = false
    /// Результат останньої перевірки (рядок під полем).
    @Published var result: AnthropicKey.Check?
    /// Проблема формату — без запиту.
    @Published var formatProblem: String?
    private var task: Task<Void, Never>?

    var waitingNetwork: Bool { result?.retryWhenOnline == true }

    func check(onSaved: @escaping () -> Void) {
        let key = text.trimmed
        result = nil; formatProblem = nil
        if let p = AnthropicKey.formatProblem(key) { formatProblem = p; return }
        checking = true
        task?.cancel()
        task = Task { [weak self] in
            let r = await AnthropicKeyVerifier.verify(key)
            guard let self, !Task.isCancelled else { return }
            self.checking = false
            guard r.canSave else { self.result = r; return }
            if AnthropicKeyVerifier.save(key) { self.text = ""; self.result = nil; onSaved() }
            else { self.formatProblem = "Не вдалося записати в Keychain" }
        }
    }

    func edited() { if !checking { result = nil; formatProblem = nil } }
}

// SET-06b · Поле API-ключа: порожньо («sk-ant-…» і «Перевірити») → перевіряю (рамка акцентом, «перевіряю — пробний запит без витрат»)
// → підходить (збережено в Keychain, далі — `ApiKeyStored`) / не підходить (червона рамка) / немає мережі (жовтий рядок,
// перевірка повториться сама, коли мережа з'явиться). Ключ не зберігається, поки не пройде перевірку.
struct ApiKeyEntry: View {
    var width: CGFloat? = 300
    /// Esc — повернутись до збереженого ключа («Змінити» в Налаштуваннях). Кнопки на макеті немає.
    var cancel: (() -> Void)? = nil
    /// Що показати одразу: збережений ключ не приймається (пауза «ключ», ST-04 → «Відкрити налаштування»).
    var initial: AnthropicKey.Check? = nil
    /// Змінюється — поле отримує фокус.
    var focusToken = 0
    let onSaved: () -> Void
    @StateObject private var s = ApiKeyEntryState()
    @ObservedObject private var network = AppModel.shared.network
    @FocusState private var focused: Bool

    private var problemTone: AnthropicKey.Check.Tone? { s.formatProblem != nil ? .bad : s.result?.tone }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                SecureField("", text: $s.text, prompt: Text("sk-ant-…"))
                    .textFieldStyle(ZFieldStyle(border: s.checking ? Z.accent : problemTone == .bad ? Z.red.opacity(0.6) : nil,
                                                icon: "key", font: .z(size: 12, design: .monospaced)))
                    .frame(width: width).frame(minHeight: 32)
                    .focused($focused)
                    .disabled(s.checking)
                    .onSubmit { s.check(onSaved: onSaved) }
                    .onChange(of: s.text) { _, _ in s.edited() }
                    .onExitCommand { cancel?() }
                    .accessibilityLabel("API-ключ Anthropic")
                if !s.checking {
                    Button("Перевірити") { s.check(onSaved: onSaved) }
                        .buttonStyle(PillButtonStyle())
                        .disabled(s.text.trimmed.isEmpty)
                }
            }
            if s.checking {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text("перевіряю — пробний запит без витрат")
                }
                .font(.z(size: 12)).foregroundStyle(Z.accentText)
            } else if let p = s.formatProblem {
                line("✗ " + p, tone: .bad)
            } else if let r = s.result {
                line(r.line, tone: r.tone)
            } else if let r = initial {
                line(r.line, tone: r.tone)
            } else {
                Text("Ключ — з console.anthropic.com → API keys. Зберігається в Keychain.")
                    .font(.z(size: 11)).foregroundStyle(Z.faint).fixedSize(horizontal: false, vertical: true)
            }
        }
        .onAppear { if focusToken > 0 { focusSoon() } }
        .onChange(of: focusToken) { _, _ in focusSoon() }
        // «Немає мережі — перевірю, коли з’явиться»: мережа повернулась — та сама перевірка ще раз.
        .onChange(of: network.isOnline) { _, online in
            if online, s.waitingNetwork, !s.text.trimmed.isEmpty { s.check(onSaved: onSaved) }
        }
    }

    private func line(_ text: String, tone: AnthropicKey.Check.Tone) -> some View {
        Text(text).font(.z(size: 12))
            .foregroundStyle(tone == .ok ? Z.green : tone == .bad ? Z.red : Z.yellow)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func focusSoon() { DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { focused = true } }
}

// SET-06b «Ключ підходить» · збережений ключ: у полі — лише останні 4 символи, «Змінити» / «Прибрати» (ConfirmDialog, ST-22).
struct ApiKeyStored: View {
    var width: CGFloat? = 300
    let change: () -> Void
    @StateObject private var confirm = Flag()

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "key").font(.z(size: 12)).foregroundStyle(Z.faint)
                    Text(AnthropicKey.masked(suffix: ApiKeySuffix.current ?? "····")).font(.z(size: 12, design: .monospaced)).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 10).frame(width: width).frame(minHeight: 32)
                .background(Z.surface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Z.line))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("API-ключ, закінчується на \(ApiKeySuffix.current ?? "")")
                Button("Змінити", action: change).buttonStyle(PillButtonStyle())
                Button("Прибрати") { confirm.on = true }.buttonStyle(PillButtonStyle())
            }
            Text(AnthropicKey.Check.valid.line).font(.z(size: 12)).foregroundStyle(Z.green)
        }
        .sheet(isPresented: $confirm.on) {
            ConfirmDialog(title: "Прибрати API-ключ з Keychain?",
                          message: "Агент повернеться на «Мій Claude». Сам ключ в Anthropic Console лишиться — щоб відкликати, зроби це там.",
                          confirm: "Прибрати", cancel: { confirm.on = false }) { _ in
                confirm.on = false
                AnthropicKeyVerifier.remove()
            }
        }
    }
}
