import Foundation

public struct FileSnapshot: Sendable {
    public let url: URL
    public let text: String
}

public enum SafeFileError: Error, LocalizedError {
    case changedSinceRead(URL)
    public var errorDescription: String? {
        switch self {
        case .changedSinceRead(let u): return "\(u.lastPathComponent) змінився після читання — запис не зроблено"
        }
    }
}

/// Правило: аппка ніколи не перезаписує файл, якщо він змінився після читання.
public enum SafeFile {
    public static func read(_ url: URL) throws -> FileSnapshot {
        FileSnapshot(url: url, text: try String(contentsOf: url, encoding: .utf8))
    }

    public static func write(_ text: String, replacing snapshot: FileSnapshot) throws {
        try LebaseFormat.guardWritable()
        let current = try String(contentsOf: snapshot.url, encoding: .utf8)
        guard current == snapshot.text else { throw SafeFileError.changedSinceRead(snapshot.url) }
        try Data(text.utf8).write(to: snapshot.url, options: .atomic)
    }
}

/// Формат бази (`versioning.md` §4, 21.11). Зміна формату — структура `tasks.md`, папки `.lebase/`, ключі `config.json`,
/// формат тредів і знахідок; нове необовʼязкове поле — ні. Міграцій ще немає (формат 1 — перший).
public enum LebaseFormat {
    public static let current = 1
    /// ST-41b (21.11): одна фраза всюди, де «лише читаю» (блокер «Сьогодні», підказки Хвостів, Агент і Збір).
    public static let readOnlyLine = "Базу оновила новіша Lebase — онови аппку. Поки лише читаю: правки не зберігаю, агент і Збір чекають."
    /// ⌥Space: текст лишається в полі.
    public static let quickLine = "Записати не можу: базу оновила новіша Lebase"
    /// Агент і Збір: черга не губиться.
    public static let waitingLine = "Агент і Збір чекають оновлення аппки — черга не губиться, піде сама після оновлення."
    private static let lock = NSLock()
    nonisolated(unsafe) private static var storedReadOnly = false

    /// База від новішої Lebase (`formatVersion` > `current`): аппка лише читає — запис через `SafeFile` і `LebaseConfig.save`
    /// відмовляє, агент не запускається. Ставить аппка при кожному читанні конфігу.
    public static var readOnly: Bool {
        get { lock.lock(); defer { lock.unlock() }; return storedReadOnly }
        set { lock.lock(); storedReadOnly = newValue; lock.unlock() }
    }

    public static func isNewer(_ version: Int?) -> Bool { (version ?? current) > current }

    public static func guardWritable(_ ro: Bool = readOnly) throws { if ro { throw LebaseFormatError.newerBase } }
}

public enum LebaseFormatError: Error, LocalizedError {
    case newerBase
    public var errorDescription: String? { "Базу оновила новіша Lebase — онови аппку. Поки лише читаю, правки не зберігаю." }
}
