import Foundation

/// «Хто чекає» з тексту задачі — евристика.
public enum WaitingDetector {
    static let name = "[А-ЯІЇЄҐ][а-яіїєґ'’ʼ]+"
    static let waitsRE = NSRegularExpression("(\(name))(?:\\s\(name))?\\s(?:чекає|нагадав|нагадала|просить|питає|просив|просила)")
    static let promisedRE = NSRegularExpression("(?:обіцяв|обіцяла|відповісти|пообіцяв)\\s+(\(name))")
    static let fromRE = NSRegularExpression("чека(?:ю|ємо|є)[^.;—]{0,40}?\\bвід\\s+(\(name))")
    static let verbRE = NSRegularExpression("(?:Відповісти|Нагадати|дати статус|скинути|надіслати|написати)\\s+(\(name))")
    static let leadRE = NSRegularExpression("^(\(name))\\s+(?:нарізати|зробити|надіслати|скинути)")

    public static func detect(in text: String) -> String? {
        func group(_ re: NSRegularExpression) -> String? {
            text.firstMatch(re).flatMap { text.substring($0.range(at: 1)) }
        }
        if let n = group(waitsRE) { return n }
        if let n = group(promisedRE), !["У", "В", "До", "На"].contains(n) { return dativeToNominative(n) }
        if let n = group(fromRE) { return genitiveToNominative(n) }
        if let n = group(verbRE) { return dativeToNominative(n) }
        if let n = group(leadRE) { return dativeToNominative(n) }
        return nil
    }

    static func dativeToNominative(_ n: String) -> String {
        replaceSuffix(n, [("ові", ""), ("еві", ""), ("єві", ""), ("ю", "й"), ("у", ""), ("і", "а"), ("ї", "я"), ("е", "а")])
    }

    static func genitiveToNominative(_ n: String) -> String {
        replaceSuffix(n, [("ія", "ій"), ("ії", "ія"), ("и", "а"), ("і", "а"), ("я", "й"), ("а", "")])
    }

    private static func replaceSuffix(_ n: String, _ rules: [(String, String)]) -> String {
        for (suf, rep) in rules where n.hasSuffix(suf) && n.count > suf.count + 2 {
            return String(n.dropLast(suf.count)) + rep
        }
        return n
    }
}
