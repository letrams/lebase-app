import Foundation
import ZvodCore

/// MOD-11f: один запит до локальної моделі за раз від усіх модулів; у черзі не більше `ModuleAI.maxQueue`,
/// кожен — до `ModuleAI.timeout` с. Відмова моделі чи відповідь не за схемою — `refused`.
@MainActor
enum ModuleAIRunner {
    enum Result { case ok(text: String?, json: String?, ms: Int), failed(ModuleAI.Reason) }

    private static var busy = false
    private static var waiters: [CheckedContinuation<Void, Never>] = []

    static func ask(prompt: String, schema: [String: Any]?) async -> Result {
        guard waiters.count + (busy ? 1 : 0) < ModuleAI.maxQueue else { return .failed(.busy) }
        if busy { await withCheckedContinuation { waiters.append($0) } } else { busy = true }
        defer { if waiters.isEmpty { busy = false } else { waiters.removeFirst().resume() } }
        #if canImport(FoundationModels)
        if #available(macOS 26, *) {
            let t0 = Date()
            let box = SchemaBox(schema)
            do {
                let r = try await withThrowingTaskGroup(of: (String?, String?).self) { g -> (String?, String?) in
                    g.addTask { @MainActor in try await LocalModuleAI.ask(prompt: prompt, schema: box.value) }
                    g.addTask { try await Task.sleep(nanoseconds: UInt64(ModuleAI.timeout * 1_000_000_000)); throw CancellationError() }
                    let first = try await g.next() ?? (nil, nil)
                    g.cancelAll()
                    return first
                }
                return .ok(text: r.0, json: r.1, ms: Int(Date().timeIntervalSince(t0) * 1000))
            } catch is CancellationError {
                return .failed(.timeout)
            } catch {
                return .failed(.refused)
            }
        }
        #endif
        return .failed(.unavailable)
    }

    /// Словник схеми з мосту — лише читається, між задачами передаємо обгорткою.
    private final class SchemaBox: @unchecked Sendable {
        let value: [String: Any]?
        init(_ v: [String: Any]?) { value = v }
    }
}
