import Foundation

/// Дія назовні, яку агент просить підтвердити (Налаштування → Агент → «Дії назовні: з підтвердженням»):
/// агент нічого не надсилає сам, а закінчує відповідь блоком ```external {json}```; аппка показує картку
/// «Агент хоче надіслати в Slack · Надіслати / Змінити / Не надсилати» (макет «Агент питає»).
public struct ExternalAction: Codable, Equatable, Sendable {
    /// «Slack», «Telegram», «Пошта», «Jira», «GitHub»…
    public var service: String
    /// Канал, адресат, задача: «#team-dev», «Марта», «APP-101».
    public var target: String?
    /// Що саме піде назовні — дослівно.
    public var text: String
    /// «надіслати» (типово), «створити», «змінити», «прокоментувати».
    public var verb: String?

    public init(service: String, target: String? = nil, text: String, verb: String? = nil) {
        self.service = service; self.target = target; self.text = text; self.verb = verb
    }

    /// Незворотна дія (21.11, рішення людини): лист, повідомлення людині, зміна чи видалення в трекері / календарі — перед
    /// «Надіслати» Touch ID. Чернетка і реакція — ні (їх видно лише тобі або легко прибрати).
    public var irreversible: Bool {
        let s = (verb ?? "надіслати").lowercased()
        let soft = ["чернетк", "draft", "реакці", "реакц", "emoji", "лайк"]
        return !soft.contains { s.contains($0) }
    }

    /// Текст відповіді без блоку і сама дія (якщо є).
    /// MAIN-04a: статус розмови, поки дія чекає «Надіслати»: «чекає тебе: надіслати в Slack».
    public var waitingLabel: String {
        let v = (verb ?? "надішли").lowercased()
        let inf = ["надішли": "надіслати", "опублікуй": "опублікувати", "відповідай": "відповісти", "відповісти": "відповісти",
                   "створи": "створити", "запроси": "запросити", "напиши": "написати", "постав": "поставити"][v] ?? v
        return "чекає тебе: \(inf) в \(service)"
    }

    public static func split(_ reply: String) -> (body: String, action: ExternalAction?) {
        guard let r = reply.range(of: "```external"),
              let e = reply.range(of: "```", range: r.upperBound..<reply.endIndex) else { return (reply, nil) }
        let json = reply[r.upperBound..<e.lowerBound]
        let body = (String(reply[..<r.lowerBound]) + String(reply[e.upperBound...])).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let a = try? JSONDecoder().decode(ExternalAction.self, from: Data(json.utf8)), !a.text.isEmpty else { return (body, nil) }
        return (body, a)
    }

    /// Що сказати агенту на «Надіслати» — дослівно те, що людина бачила в картці.
    public var confirmPrompt: String {
        "Підтверджую: \(verb ?? "надішли") в \(service)\(target.map { " (\($0))" } ?? "") саме цей текст, без змін, і нічого більше назовні:\n\n\(text)"
    }

    /// Чернетка в поле на «Змінити».
    public var draft: String {
        "\((verb ?? "надішли").capitalizedFirstLetter) в \(service)\(target.map { " \($0)" } ?? ""): \(text)"
    }

    /// Як попросити агента в режимі «з підтвердженням».
    public static let systemPrompt = """
    Зовнішні дії (надіслати чи змінити щось у Slack, Telegram, пошті, Jira, календарі, GitHub — повідомлення, коментарі, PR, задачі): \
    сам НЕ виконуй. Читати можна. Підготуй дію і закінчи відповідь блоком (по одній дії за раз, нічого після блоку):
    ```external
    {"service": "Slack", "target": "#канал або адресат", "verb": "надіслати", "text": "дослівний текст"}
    ```
    Я підтверджу в аппці («Підтверджую: …») — тоді виконай рівно це: аппка пропустить один виклик інструмента цього сервісу і лише з дослівним текстом із картки.
    """
}

/// «Відповісти…» на питання зі збору (MAIN-10): що аппка обіцяє людині й що просить в агента — за «Дії назовні».
/// 11.11: поле казало «агент передасть», тост — «Агент відповідає», а в режимі «лише чернетки» агент закінчував
/// «відправиш сам» — обіцянка і результат мають збігатись.
public enum ZvodkaAnswer {
    /// Хто надішле відповідь у джерело.
    public enum Sends: Sendable { case human, afterConfirm, agent }

    public static func placeholder(sends: Sends) -> String {
        switch sends {
        case .human: return "Що відповісти — агент складе текст, надішлеш сам"
        case .afterConfirm: return "Що відповісти — агент складе текст і спитає перед відправкою"
        case .agent: return "Що відповісти — агент передасть"
        }
    }

    public static func toast(sends: Sends, queued: Bool) -> String {
        switch sends {
        case .human: return queued ? "У черзі: агент складе чернетку, надішлеш сам" : "Агент складає чернетку — надішлеш сам"
        case .afterConfirm: return queued ? "У черзі: агент складе відповідь і спитає перед відправкою" : "Агент складає відповідь — спитає перед відправкою"
        case .agent: return queued ? "Відповідь — у черзі агента" : "Агент відповідає"
        }
    }

    public static func prompt(source: String?, question: String, answer: String, sends: Sends) -> String {
        var lines = ["Питання до мене від \(source ?? "джерела"): «\(question)»", "Моя відповідь (передай своїми словами, коротко): \(answer)"]
        switch sends {
        case .human:
            lines.append("Сам нічого не надсилай. Дай готовий текст відповіді окремим блоком цитати мовою чату — я скопіюю і надішлю сам. "
                         + "Перший рядок твоєї відповіді: «Чернетка готова — надішли сам». У хвості пиши «підготував чернетку», не «відповів».")
        case .afterConfirm:
            lines.append("Склади відповідь мовою чату і попроси підтвердження перед відправкою.")
        case .agent:
            lines.append("Надішли відповідь у той самий чат мовою чату.")
        }
        return lines.joined(separator: "\n")
    }
}

extension String {
    var capitalizedFirstLetter: String { prefix(1).uppercased() + dropFirst() }
}

/// Тред → «зроби хвостом» (MAIN-40, 20.11): агент не пише `tasks.md` сам, а закінчує відповідь блоком
/// ```task з одним рядком задачі; аппка показує картку «Агент пропонує хвіст» — людина правиться і ↵ (джерело «тред»).
public enum TaskProposal {
    public static let source = "тред"

    public static let maxTasks = 5

    /// Текст відповіді без блоку і задачі з нього (MAIN-40a, 20.11): кожен рядок блоку — окремий хвіст, до `maxTasks`.
    public static func split(_ reply: String) -> (body: String, tasks: [String]) {
        guard let r = reply.range(of: "```task"),
              let e = reply.range(of: "```", range: r.upperBound..<reply.endIndex) else { return (reply, []) }
        let raw = String(reply[r.upperBound..<e.lowerBound])
        let body = (String(reply[..<r.lowerBound]) + String(reply[e.upperBound...])).trimmingCharacters(in: .whitespacesAndNewlines)
        let lines = raw.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: #"^[-*]\s*(\[ \]\s*)?"#, with: "", options: .regularExpression) }
            .filter { !$0.isEmpty }
        return (body, Array(lines.prefix(maxTasks)))
    }

    /// Запит «Зроби хвостом» з шапки треду (MAIN-40a).
    public static let ask = "Зроби з цього хвіст: що мені лишилось зробити після цієї розмови."

}
