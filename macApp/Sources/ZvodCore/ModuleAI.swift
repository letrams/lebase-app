import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Експериментально (MOD-11f, 24.11): локальна модель Apple для модулів — `lebase.ai.ask(prompt, {schema})` у панелі,
/// `lebase.ai.feedback(id, outcome)` — чи згодилась підказка. Модуль дає моделі лише те, що сам прочитав у межах `reads`;
/// модель нічого не відправляє, тож окремої згоди немає — лише рядок дозволу. `local-model.md` «Модулям».
public enum ModuleAI {
    public enum Reason: String, Sendable {
        /// Маніфест без `"ai": "local"` або схема поза підмножиною.
        case denied
        /// Перемикач «Локальна модель» у Лабораторії вимкнено.
        case off
        /// Модель недоступна на цьому Mac.
        case unavailable
        /// Запит довший за межу (не обрізаємо мовчки).
        case tooLong = "too_long"
        /// Модель відмовилась (обмеження безпеки) або відповіла не за схемою.
        case refused
        /// Черга від усіх модулів довша за `maxQueue`.
        case busy
        case timeout

        /// Причина простими словами — другий рядок збою в історії моделі (SET-14d).
        public var human: String {
            switch self {
            case .denied: return "модуль не просив локальну модель або запит не за правилами"
            case .off: return "локальну модель вимкнено в Лабораторії"
            case .unavailable: return "модель недоступна на цьому Mac"
            case .tooLong: return "запит задовгий для локальної моделі"
            case .refused: return "модель відмовилась або відповіла не за форматом"
            case .busy: return "забагато запитів від модулів одночасно"
            case .timeout: return "модель не відповіла за \(Int(ModuleAI.timeout)) с"
            }
        }
    }

    /// ≈ 3K токенів на вхід разом з інструкцією — за символами, з запасом під кирилицю.
    public static let maxChars = 6000
    public static let maxQueue = 5
    public static let timeout: Double = 30

    public static func wants(_ m: ModuleManifest) -> Bool { m.ai == "local" }

    /// Чи можна взагалі питати: маніфест, перемикач, модель, довжина.
    public static func check(_ m: ModuleManifest, prompt: String, enabled: Bool, status: LocalModel.Status) -> Reason? {
        guard wants(m) else { return .denied }
        guard enabled else { return .off }
        guard status.isAvailable else { return .unavailable }
        guard !prompt.trimmed.isEmpty, prompt.count <= maxChars else { return .tooLong }
        return nil
    }

    /// Підмножина JSON Schema: object (properties, required), array (items), string (enum), number, integer, boolean.
    public static func schemaSupported(_ s: Any) -> Bool {
        guard let d = s as? [String: Any], let type = d["type"] as? String else { return false }
        switch type {
        case "object":
            guard let props = d["properties"] as? [String: Any], !props.isEmpty else { return false }
            return props.values.allSatisfy(schemaSupported)
        case "array":
            guard let items = d["items"] else { return false }
            return schemaSupported(items)
        case "string":
            if let e = d["enum"] { return (e as? [String])?.isEmpty == false }
            return true
        case "number", "integer", "boolean": return true
        default: return false
        }
    }

    // MARK: Рядки (MOD-11f)

    public static let rightTitle = "Локальна модель"
    public static let rightDetail = "на цьому Mac, без мережі"
    public static let rightNote = "підказки з того, що модуль і так читає; приватне — ніколи"

    /// «+ Локальна модель · на цьому Mac, без мережі» у «Нових дозволах» заміни — без «!» і без галочки згоди.
    public static func added(from old: ModuleManifest, to new: ModuleManifest) -> String? {
        wants(new) && !wants(old) ? "+ \(rightTitle) · \(rightDetail)" : nil
    }

    /// Рядок під дозволом у налаштуваннях модуля: стата підказок модуля.
    /// Без `feedback` — «підказок: N, збоїв: M»; ще нічого — nil.
    public static func statsLine(_ k: LocalModelStats.Kind?) -> String? {
        guard let k, k.total > 0 || k.timed > 0 else { return nil }
        if k.decided > 0 {
            let base = "підказки модуля: прийнято \(k.accepted + k.edited) з \(k.decided)"
            return base + (k.useful.map { " · \(Int(($0 * 100).rounded())) %" } ?? " · рано судити")
        }
        return "підказок: \(k.timed), збоїв: \(k.failed)"
    }

    public static func statKind(_ moduleId: String) -> String { "module:" + moduleId }
}

#if canImport(FoundationModels)
@available(macOS 26, *)
public enum LocalModuleAI {
    /// Текст або дані за схемою (JSON-рядком). Модуль повторює власний промпт — інструкція коротка і нейтральна.
    public static func ask(prompt: String, schema: [String: Any]?) async throws -> (text: String?, json: String?) {
        let session = LanguageModelSession(instructions: "Ти допомагаєш модулю застосунку Lebase. Відповідай коротко, українською, якщо не попрошено інакше.")
        guard let schema else { return (try await session.respond(to: prompt).content, nil) }
        var deps: [DynamicGenerationSchema] = []
        var n = 0
        let root = dynamic(schema, name: "Root", deps: &deps, counter: &n)
        let gs = try GenerationSchema(root: root, dependencies: deps)
        let r = try await session.respond(to: prompt, schema: gs)
        return (nil, r.content.jsonString)
    }

    static func dynamic(_ s: [String: Any], name: String, deps: inout [DynamicGenerationSchema], counter: inout Int) -> DynamicGenerationSchema {
        let desc = s["description"] as? String
        switch s["type"] as? String {
        case "object":
            let props = (s["properties"] as? [String: Any]) ?? [:]
            let required = Set((s["required"] as? [String]) ?? Array(props.keys))
            let ps = props.keys.sorted().map { k -> DynamicGenerationSchema.Property in
                counter += 1
                let sub = dynamic(props[k] as? [String: Any] ?? [:], name: "\(name)_\(k)_\(counter)", deps: &deps, counter: &counter)
                return .init(name: k, description: (props[k] as? [String: Any])?["description"] as? String, schema: sub, isOptional: !required.contains(k))
            }
            return DynamicGenerationSchema(name: name, description: desc, properties: ps)
        case "array":
            counter += 1
            let item = dynamic(s["items"] as? [String: Any] ?? [:], name: "\(name)_item_\(counter)", deps: &deps, counter: &counter)
            return DynamicGenerationSchema(arrayOf: item)
        case "string":
            if let e = s["enum"] as? [String] { return DynamicGenerationSchema(name: name, description: desc, anyOf: e) }
            return DynamicGenerationSchema(type: String.self)
        case "integer": return DynamicGenerationSchema(type: Int.self)
        case "number": return DynamicGenerationSchema(type: Double.self)
        case "boolean": return DynamicGenerationSchema(type: Bool.self)
        default: return DynamicGenerationSchema(type: String.self)
        }
    }
}
#endif
