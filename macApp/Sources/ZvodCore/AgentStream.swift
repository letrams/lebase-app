import Foundation

/// Одна подія з `claude -p … --output-format stream-json --verbose`. Беремо лише те, що треба UI;
/// сирі рядки все одно лягають у `.lebase/runs/*.jsonl` як є.
public enum AgentEvent: Equatable, Sendable {
    case started(sessionId: String)
    case text(String)
    case toolUse(name: String, summary: String)
    case toolResult(isError: Bool)
    case result(AgentResult)
    case other(type: String)

    public static func parse(line: String) -> AgentEvent? {
        guard let data = line.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = obj["type"] as? String else { return nil }
        switch type {
        case "system":
            if obj["subtype"] as? String == "init", let sid = obj["session_id"] as? String { return .started(sessionId: sid) }
            return .other(type: "system")
        case "assistant":
            guard let message = obj["message"] as? [String: Any], let content = message["content"] as? [[String: Any]] else { return .other(type: type) }
            var texts: [String] = []
            for block in content {
                switch block["type"] as? String {
                case "text":
                    if let t = block["text"] as? String, !t.isEmpty { texts.append(t) }
                case "tool_use":
                    let name = block["name"] as? String ?? "?"
                    let input = block["input"] as? [String: Any] ?? [:]
                    return .toolUse(name: name, summary: toolSummary(name: name, input: input))
                default: break
                }
            }
            return texts.isEmpty ? .other(type: type) : .text(texts.joined(separator: "\n"))
        case "user":
            guard let message = obj["message"] as? [String: Any], let content = message["content"] as? [[String: Any]],
                  let r = content.first(where: { $0["type"] as? String == "tool_result" }) else { return .other(type: type) }
            return .toolResult(isError: r["is_error"] as? Bool ?? false)
        case "result":
            return .result(AgentResult(
                success: (obj["subtype"] as? String) == "success" && !(obj["is_error"] as? Bool ?? false),
                subtype: obj["subtype"] as? String ?? "",
                text: (obj["result"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                    ?? (obj["errors"] as? [String] ?? []).joined(separator: "\n"),
                sessionId: obj["session_id"] as? String,
                costUSD: obj["total_cost_usd"] as? Double,
                turns: obj["num_turns"] as? Int,
                durationMs: obj["duration_ms"] as? Int))
        default:
            return .other(type: type)
        }
    }

    /// Файли, які рядок стріму пише (Edit/Write/MultiEdit/NotebookEdit) — щоб у паралельних запусках
    /// комітити кожному своє. Шляхи як у вводі інструмента (зазвичай абсолютні).
    public static func writtenPaths(line: String) -> [String] {
        guard line.contains("\"tool_use\""), let data = line.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any], obj["type"] as? String == "assistant",
              let content = (obj["message"] as? [String: Any])?["content"] as? [[String: Any]] else { return [] }
        return content.compactMap { block in
            guard block["type"] as? String == "tool_use", let name = block["name"] as? String,
                  ["Edit", "Write", "MultiEdit", "NotebookEdit"].contains(name), let input = block["input"] as? [String: Any] else { return nil }
            return (input["file_path"] as? String) ?? (input["notebook_path"] as? String)
        }
    }

    /// Коротко, що робить інструмент: «Read tasks.md», «Bash git status», «mcp__telegram__get_messages».
    static func toolSummary(name: String, input: [String: Any]) -> String {
        func short(_ s: String, _ n: Int = 80) -> String {
            let one = s.replacingOccurrences(of: "\n", with: " ")
            return one.count > n ? String(one.prefix(n)) + "…" : one
        }
        func file(_ key: String) -> String? {
            guard let p = input[key] as? String else { return nil }
            return p.hasPrefix("/") ? (p as NSString).lastPathComponent : p
        }
        switch name {
        case "Read", "Edit", "Write", "MultiEdit", "NotebookEdit":
            return [name, file("file_path")].compactMap { $0 }.joined(separator: " ")
        case "Bash":
            return "Bash " + short(input["command"] as? String ?? "")
        case "Grep", "Glob":
            return "\(name) " + short(input["pattern"] as? String ?? "")
        case "Task", "Agent":
            return "\(name) " + short(input["description"] as? String ?? "")
        case "Skill":
            return "Skill /" + (input["skill"] as? String ?? "")
        default:
            if let q = input["query"] as? String { return "\(name) " + short(q, 60) }
            return name
        }
    }
}

public struct AgentResult: Equatable, Sendable {
    public var success: Bool
    public var subtype: String
    public var text: String
    public var sessionId: String?
    public var costUSD: Double?
    public var turns: Int?
    public var durationMs: Int?

    /// Агент у -p не може спитати по-справжньому — але якщо відповідь закінчується питанням, це питання до мене.
    public var looksLikeQuestion: Bool {
        guard let last = text.split(separator: "\n").map({ String($0).trimmed }).last(where: { !$0.isEmpty }) else { return false }
        return last.hasSuffix("?")
    }
}
