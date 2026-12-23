import Foundation

/// Лапки для рядків, що йдуть у `/bin/sh -c` і в AppleScript: імена серверів, шляхи профілю,
/// змінні оточення раніше вставлялись як є.
public enum ShellQuote {
    /// `it's` → `'it'\''s'` — один аргумент shell, що б у ньому не було.
    public static func sh(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    /// Рядковий літерал AppleScript: екрановані `\` і `"`, перенос рядка — пробіл.
    public static func appleScript(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: " ") + "\""
    }

    /// Ім'я змінної оточення: лише `[A-Za-z_][A-Za-z0-9_]*`, інакше nil.
    public static func envName(_ s: String) -> String? {
        guard let f = s.unicodeScalars.first, f.isASCII, CharacterSet.letters.contains(f) || f == "_",
              s.unicodeScalars.allSatisfy({ $0.isASCII && (CharacterSet.alphanumerics.contains($0) || $0 == "_") }) else { return nil }
        return s
    }
}
