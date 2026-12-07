import Foundation

/// Подготовка текста для Supertonic 3 — перенос `UnicodeProcessor._preprocess_text`
/// из официального пакета supertonic (MIT) с двумя правками, проверенными в Android-версии:
/// длинное тире → «, » (естественная пауза) и «ёлочки» → обычные кавычки.
enum TextPrep {
    /// 31 язык Supertonic 3 + «na» для неизвестного.
    static let languages: Set<String> = [
        "en", "ko", "ja", "ar", "bg", "cs", "da", "de", "el", "es", "et", "fi", "fr", "hi", "hr", "hu",
        "id", "it", "lt", "lv", "nl", "pl", "pt", "ro", "ru", "sk", "sl", "sv", "tr", "uk", "vi", "na",
    ]

    private static let emoji = try! NSRegularExpression(pattern:
        "[\\x{1F600}-\\x{1F64F}\\x{1F300}-\\x{1F5FF}\\x{1F680}-\\x{1F6FF}\\x{1F700}-\\x{1F77F}" +
        "\\x{1F780}-\\x{1F7FF}\\x{1F800}-\\x{1F8FF}\\x{1F900}-\\x{1F9FF}\\x{1FA00}-\\x{1FA6F}" +
        "\\x{1FA70}-\\x{1FAFF}\\x{2600}-\\x{26FF}\\x{2700}-\\x{27BF}\\x{1F1E6}-\\x{1F1FF}]+")

    private static let symbols: [(String, String)] = [
        ("\u{2013}", "-"), ("\u{2011}", "-"), ("\u{2014}", ", "), ("\u{00AF}", " "), ("_", " "),
        ("\u{201C}", "\""), ("\u{201D}", "\""), ("\u{2018}", "'"), ("\u{2019}", "'"),
        ("\u{00AB}", "\""), ("\u{00BB}", "\""), ("\u{00B4}", "'"), ("`", "'"),
        ("[", " "), ("]", " "), ("|", " "), ("/", " "), ("#", " "), ("→", " "), ("←", " "),
    ]
    private static let special = try! NSRegularExpression(pattern: "[♥☆♡©\\\\]")
    private static let abbreviations: [(String, String)] = [
        ("@", " at "), ("e.g.,", "for example, "), ("i.e.,", "that is, "),
    ]
    private static let spacing: [(NSRegularExpression, String)] = [
        (" ,", ","), (" \\.", "."), (" !", "!"), (" \\?", "?"), (" ;", ";"), (" :", ":"), (" '", "'"),
    ].map { (try! NSRegularExpression(pattern: $0.0), $0.1) }
    private static let dupQuotes = try! NSRegularExpression(pattern: "([\"'`])\\1+")
    private static let spaces = try! NSRegularExpression(pattern: "\\s+")
    private static let ending = try! NSRegularExpression(
        pattern: "[.!?;:,'\"')\\]}…。」』】〉》›»]$")

    static func replace(_ re: NSRegularExpression, in s: String, with t: String) -> String {
        re.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: t)
    }

    /// Текст → строка для модели, например «<en>Hello, world.</en>».
    static func prepare(_ raw: String, lang: String) -> String {
        var text = raw.decomposedStringWithCompatibilityMapping   // NFKD
        text = replace(emoji, in: text, with: "")
        for (a, b) in symbols { text = text.replacingOccurrences(of: a, with: b) }
        text = replace(special, in: text, with: "")
        for (a, b) in abbreviations { text = text.replacingOccurrences(of: a, with: b) }
        for (re, t) in spacing { text = replace(re, in: text, with: t) }
        text = replace(dupQuotes, in: text, with: "$1")
        text = replace(spaces, in: text, with: " ").trimmingCharacters(in: .whitespaces)
        if ending.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) == nil {
            text += "."
        }
        let tag = languages.contains(lang) ? lang : "na"
        return "<\(tag)>\(text)</\(tag)>"
    }

    /// Есть ли что произносить (не одни знаки препинания).
    static func isSpeakable(_ s: String) -> Bool {
        s.unicodeScalars.contains { CharacterSet.letters.contains($0) || CharacterSet.decimalDigits.contains($0) }
    }

    /// Строка → номера символов по таблице unicode_indexer.json (−1 и неизвестные → 0).
    static func ids(_ prepared: String, indexer: [Int]) -> [Int64] {
        prepared.unicodeScalars.map { u in
            let v = Int(u.value)
            guard v < indexer.count else { return 0 }
            let id = indexer[v]
            return id < 0 ? 0 : Int64(id)
        }
    }
}
