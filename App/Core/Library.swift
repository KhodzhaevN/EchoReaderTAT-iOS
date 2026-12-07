import Foundation

/// Книга на полке.
struct BookEntry: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var title: String
    var fileName: String
    var format: BookFormat
    var language: String
    var sentenceCount: Int
    var position: Int = 0          // номер предложения, на котором остановились
    var added: Date = Date()
    var opened: Date = Date()

    var progress: Double { sentenceCount > 0 ? Double(position) / Double(sentenceCount) : 0 }
}

/// Запись словарика: слово или фраза с переводом и примером, где встретилось.
struct VocabItem: Codable, Identifiable, Equatable {
    enum Kind: String, Codable { case word, phrase }

    var id: UUID = UUID()
    var kind: Kind
    var text: String
    var translation: String
    var context: String = ""
    var contextTranslation: String = ""
    var book: String = ""
    var created: Date = Date()
}

/// Хранение в JSON-файле: надёжно, просто и переживает обновления приложения.
final class JSONStore<T: Codable> {
    let url: URL
    init(url: URL) { self.url = url }

    func load(default value: T) -> T {
        guard let data = try? Data(contentsOf: url) else { return value }
        return (try? Self.decoder.decode(T.self, from: data)) ?? value
    }

    func save(_ value: T) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Self.encoder.encode(value).write(to: url, options: .atomic)
    }

    static var encoder: JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }
    static var decoder: JSONDecoder {
        return JSONDecoder()
    }
}

enum Vocabulary {
    /// Добавить без дублей: то же слово (без учёта регистра) обновляется, а не повторяется.
    static func add(_ item: VocabItem, to list: inout [VocabItem]) -> Bool {
        let key = item.text.lowercased()
        if let i = list.firstIndex(where: { $0.text.lowercased() == key }) {
            var old = list[i]
            if !item.translation.isEmpty { old.translation = item.translation }
            if !item.context.isEmpty { old.context = item.context; old.contextTranslation = item.contextTranslation }
            list[i] = old
            return false
        }
        list.insert(item, at: 0)
        return true
    }

    /// TSV как у EchoReaderTAT (Android) и ContexTAT: слово, перевод, пример, перевод примера,
    /// вид, книга, эмодзи, объяснение en, объяснение ru. Открывается в Excel/Anki/Quizlet.
    static func tsv(_ items: [VocabItem]) -> String {
        func clean(_ s: String) -> String {
            s.replacingOccurrences(of: "\t", with: " ").replacingOccurrences(of: "\r", with: " ")
                .replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        }
        return items.map { i in
            [i.text, i.translation, i.context, i.contextTranslation,
             i.kind == .word ? "01_базовые" : "03_фразы", i.book, "", "", ""].map(clean).joined(separator: "\t")
        }.joined(separator: "\n") + (items.isEmpty ? "" : "\n")
    }

    /// Обратно из TSV (своя выгрузка, ContexTAT, EchoReaderTAT для Android).
    static func parseTSV(_ text: String) -> [VocabItem] {
        text.components(separatedBy: .newlines).compactMap { line in
            let c = line.components(separatedBy: "\t").map { $0.trimmingCharacters(in: .whitespaces) }
            guard c.count >= 2, !c[0].isEmpty, !c[1].isEmpty,
                  !["term", "слово", "word"].contains(c[0].lowercased()) else { return nil }
            func col(_ i: Int) -> String { i < c.count ? c[i] : "" }
            let kind: VocabItem.Kind = col(4) == "03_фразы" || c[0].contains(" ") ? .phrase : .word
            return VocabItem(kind: kind, text: c[0], translation: c[1], context: col(2),
                             contextTranslation: col(3), book: col(5))
        }
    }
}
