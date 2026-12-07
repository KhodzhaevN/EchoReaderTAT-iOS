import Foundation

/// Разбивка текста. На iPhone предложения режет NLTokenizer (точнее), а этот код —
/// запасной путь и то, что проверяется тестами.
enum Chunker {
    private static let abbreviations = [
        "Mr.", "Mrs.", "Ms.", "Dr.", "Prof.", "Sr.", "Jr.", "Ph.D.", "etc.", "e.g.", "i.e.", "vs.",
        "Inc.", "Ltd.", "Co.", "Corp.", "St.", "Ave.", "Blvd.", "т.е.", "т.д.", "т.п.", "г.", "гг.",
    ]
    private static let paragraphBreak = try! NSRegularExpression(pattern: "\\n\\s*\\n+")
    private static let lineBreak = try! NSRegularExpression(pattern: "[ \\t]*\\r?\\n[ \\t]*")
    private static let word = try! NSRegularExpression(pattern: "[\\p{L}\\p{M}\\p{N}]+(?:['’\\-][\\p{L}\\p{M}\\p{N}]+)*")

    /// Абзацы: пустая строка или перевод строки (в книгах каждый абзац — своя строка).
    static func paragraphs(_ text: String) -> [String] {
        text.replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    /// Предложения внутри абзаца: после . ! ? … (и кавычки/скобки за ними) и пробела,
    /// если перед точкой не сокращение и не одиночная заглавная буква («J. K. Rowling»).
    static func sentences(_ paragraph: String) -> [String] {
        let chars = Array(paragraph)
        var out: [String] = []
        var start = 0
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if c == "." || c == "!" || c == "?" || c == "…" {
                var j = i + 1
                while j < chars.count, ".!?…\"'”’»)]".contains(chars[j]) { j += 1 }
                if j < chars.count, chars[j].isWhitespace {
                    let piece = String(chars[start..<j])
                    // после пробела строчная буква — это не конец предложения: «"Stop!" he said»
                    var k = j
                    while k < chars.count, chars[k].isWhitespace { k += 1 }
                    let nextIsLower = k < chars.count && chars[k].isLowercase
                    if !nextIsLower, c != "." || !endsWithAbbreviation(piece) {
                        let s = piece.trimmingCharacters(in: .whitespaces)
                        if !s.isEmpty { out.append(s) }
                        start = j
                    }
                }
                i = j
                continue
            }
            i += 1
        }
        let tail = String(chars[start...]).trimmingCharacters(in: .whitespaces)
        if !tail.isEmpty { out.append(tail) }
        return out
    }

    private static func endsWithAbbreviation(_ s: String) -> Bool {
        let t = s.trimmingCharacters(in: .whitespaces)
        if abbreviations.contains(where: { t.hasSuffix(" " + $0) || t == $0 }) { return true }
        // одиночная заглавная буква: «J.», «A.»
        let scalars = Array(t)
        if scalars.count >= 2, scalars[scalars.count - 1] == ".", scalars[scalars.count - 2].isUppercase,
           scalars.count == 2 || !scalars[scalars.count - 3].isLetter {
            return true
        }
        return false
    }

    /// Фрагменты для модели: предложения, склеенные до maxLength; слишком длинное
    /// предложение режется по запятым/точкам с запятой, а затем по словам.
    static func chunks(_ text: String, maxLength: Int = 300) -> [String] {
        var out: [String] = []
        for p in paragraphs(text) {
            var current = ""
            for s in sentences(p).flatMap({ splitLong($0, maxLength) }) {
                if current.isEmpty {
                    current = s
                } else if current.count + 1 + s.count <= maxLength {
                    current += " " + s
                } else {
                    out.append(current)
                    current = s
                }
            }
            if !current.isEmpty { out.append(current) }
        }
        return out
    }

    private static func splitLong(_ s: String, _ maxLength: Int) -> [String] {
        guard s.count > maxLength else { return [s] }
        var parts: [String] = []
        var current = ""
        // сначала по знакам паузы, сохраняя их
        var pieces: [String] = []
        var buf = ""
        for ch in s {
            buf.append(ch)
            if ",;:".contains(ch) { pieces.append(buf); buf = "" }
        }
        if !buf.isEmpty { pieces.append(buf) }
        for piece in pieces.flatMap({ $0.count > maxLength ? byWords($0, maxLength) : [$0] }) {
            if current.count + piece.count <= maxLength {
                current += piece
            } else {
                if !current.trimmingCharacters(in: .whitespaces).isEmpty {
                    parts.append(current.trimmingCharacters(in: .whitespaces))
                }
                current = piece
            }
        }
        if !current.trimmingCharacters(in: .whitespaces).isEmpty {
            parts.append(current.trimmingCharacters(in: .whitespaces))
        }
        return parts
    }

    private static func byWords(_ s: String, _ maxLength: Int) -> [String] {
        var out: [String] = []
        var current = ""
        for w in s.split(separator: " ") {
            if !current.isEmpty, current.count + 1 + w.count > maxLength {
                out.append(current + " ")
                current = String(w)
            } else {
                current += (current.isEmpty ? "" : " ") + w
            }
        }
        if !current.isEmpty { out.append(current) }
        return out
    }

    /// Слова предложения с их диапазонами — для нажатий по слову.
    static func words(_ sentence: String) -> [(word: String, range: Range<String.Index>)] {
        let ns = NSRange(sentence.startIndex..., in: sentence)
        return word.matches(in: sentence, range: ns).compactMap { m in
            guard let r = Range(m.range, in: sentence) else { return nil }
            return (String(sentence[r]), r)
        }
    }

    /// Слово, очищенное для словаря и перевода: «Castle’s» → «castle’s» без кавычек по краям.
    static func cleanWord(_ w: String) -> String {
        w.trimmingCharacters(in: CharacterSet.letters.union(.decimalDigits).inverted)
    }
}
