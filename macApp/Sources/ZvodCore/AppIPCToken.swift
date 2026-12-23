import CryptoKit
import Foundation
import Security

/// Токен `lebase-mcp` → аппка. `module/sync` і `debug/check` ходять через `lebase://`, а цю схему може
/// відкрити будь-яка сторінка чи лист. Тож у релізі ці маршрути приймаються лише з `token=` — випадковим рядком
/// у файлі з правами 0600 в `~/Library/Application Support/Lebase/ipc/`. Файл свій для кожного бандла (dev-збірка
/// в `.build/` і `/Applications` не перезаписують одна одній), створює його аппка при запуску, читає `lebase-mcp`
/// при кожному виклику. Від агента це не захищає (він працює від тієї ж людини і файл прочитає) — лише від посилань ззовні.
public enum AppIPCToken {
    public static let queryName = "token"

    public static func file(bundlePath: String, home: String = NSHomeDirectory()) -> URL {
        let real = URL(fileURLWithPath: bundlePath).resolvingSymlinksInPath().standardizedFileURL.path
        let h = SHA256.hash(data: Data(real.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
        return URL(fileURLWithPath: home).appendingPathComponent("Library/Application Support/Lebase/ipc/token-\(h)")
    }

    /// Прочитати токен (для `lebase-mcp`); nil — файлу немає, він порожній або йому не можна вірити: не звичайний файл
    /// (симлінк, FIFO), не цього користувача чи доступний іншим.
    public static func read(bundlePath: String, home: String = NSHomeDirectory()) -> String? {
        let path = file(bundlePath: bundlePath, home: home).path
        let fd = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var st = stat()
        guard fstat(fd, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG, st.st_uid == getuid(), st.st_mode & 0o077 == 0,
              st.st_size > 0, st.st_size < 1024 else { return nil }
        var buf = [UInt8](repeating: 0, count: Int(st.st_size))
        guard Foundation.read(fd, &buf, buf.count) == buf.count else { return nil }
        let t = String(decoding: buf, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }

    /// Токен аппки: наявний або новий (32 випадкові байти, hex), файл — 0600, папка — 0700.
    @discardableResult
    public static func ensure(bundlePath: String, home: String = NSHomeDirectory()) -> String? {
        if let t = read(bundlePath: bundlePath, home: home), t.count >= 32 { return t }
        let url = file(bundlePath: bundlePath, home: home), fm = FileManager.default
        do {
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                   attributes: [.posixPermissions: 0o700])
            var bytes = [UInt8](repeating: 0, count: 32)
            guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { return nil }
            let t = bytes.map { String(format: "%02x", $0) }.joined()
            // Файл, якому не віримо (симлінк, чужий, з ширшими правами), — геть; новий — лише ексклюзивно, без переходу за симлінком.
            unlink(url.path)
            let fd = open(url.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
            guard fd >= 0 else { return nil }
            defer { close(fd) }
            let d = Array(t.utf8)
            guard write(fd, d, d.count) == d.count else { return nil }
            return t
        } catch { return nil }
    }

    /// Порівняння без раннього виходу.
    public static func matches(_ given: String?, expected: String?) -> Bool {
        guard let g = given, let e = expected, g.utf8.count == e.utf8.count, !e.isEmpty else { return false }
        return zip(g.utf8, e.utf8).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
    }
}
