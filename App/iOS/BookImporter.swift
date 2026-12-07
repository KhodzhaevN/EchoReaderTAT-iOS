import Foundation
import NaturalLanguage
import PDFKit
import ZIPFoundation

/// Предложения и язык средствами iPhone (NaturalLanguage) — точнее самодельных правил.
enum Segmenter {
    static func sentences(_ paragraph: String) -> [String] {
        let tok = NLTokenizer(unit: .sentence)
        tok.string = paragraph
        var out: [String] = []
        tok.enumerateTokens(in: paragraph.startIndex..<paragraph.endIndex) { r, _ in
            let s = paragraph[r].trimmingCharacters(in: .whitespacesAndNewlines)
            if !s.isEmpty { out.append(s) }
            return true
        }
        // очень длинные «предложения» (стихи, списки без точек) режем ещё раз своими правилами
        return out.isEmpty ? Chunker.sentences(paragraph) : out
    }

    /// Язык книги по первым абзацам: код для Supertonic (en, ru, …) или «en».
    static func language(of paragraphs: [String]) -> String {
        let sample = paragraphs.prefix(60).joined(separator: " ")
        let r = NLLanguageRecognizer()
        r.processString(String(sample.prefix(5000)))
        guard let code = r.dominantLanguage?.rawValue else { return "en" }
        let short = String(code.prefix(2))
        return TextPrep.languages.contains(short) ? short : "en"
    }
}

/// Добавление книги: копия файла в папку приложения → текст → абзацы и предложения → JSON.
enum BookImporter {
    static var booksDir: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Books", isDirectory: true)
    }

    static func textURL(_ book: BookEntry) -> URL {
        booksDir.appendingPathComponent(book.id.uuidString + ".json")
    }

    static func load(_ book: BookEntry) throws -> BookText {
        try JSONDecoder().decode(BookText.self, from: Data(contentsOf: textURL(book)))
    }

    /// Выполняется вне главного потока: большие книги разбираются несколько секунд.
    static func importBook(from source: URL) throws -> BookEntry {
        let name = source.lastPathComponent
        guard let format = BookFormat.from(fileName: name) else {
            throw BookError.unsupported((name as NSString).pathExtension)
        }
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }

        try FileManager.default.createDirectory(at: booksDir, withIntermediateDirectories: true)
        let id = UUID()
        let copy = booksDir.appendingPathComponent("\(id.uuidString).\(format.rawValue)")
        try FileManager.default.copyItem(at: source, to: copy)

        let fallbackTitle = (name as NSString).deletingPathExtension
        var title: String?
        var paragraphs: [String]
        switch format {
        case .txt:
            paragraphs = BookParsers.txt(try Data(contentsOf: copy))
        case .fb2:
            let r = BookParsers.fb2(try Data(contentsOf: copy))
            title = r.title
            paragraphs = r.paragraphs
        case .epub:
            let archive = try Archive(url: copy, accessMode: .read, pathEncoding: nil)
            let r = try BookParsers.epub { path in
                guard let entry = archive[path] else { return nil }
                var data = Data()
                _ = try? archive.extract(entry, skipCRC32: true) { data.append($0) }
                return data
            }
            title = r.title
            paragraphs = r.paragraphs
        case .pdf:
            paragraphs = pdfParagraphs(copy)
        }

        let language = Segmenter.language(of: paragraphs)
        let text = try BookParsers.build(title: title ?? fallbackTitle, language: language,
                                         paragraphs: paragraphs, split: Segmenter.sentences)
        let entry = BookEntry(id: id, title: text.title, fileName: copy.lastPathComponent, format: format,
                              language: language, sentenceCount: text.sentenceCount)
        try JSONEncoder().encode(text).write(to: textURL(entry), options: .atomic)
        return entry
    }

    static func delete(_ book: BookEntry) {
        try? FileManager.default.removeItem(at: booksDir.appendingPathComponent(book.fileName))
        try? FileManager.default.removeItem(at: textURL(book))
    }

    /// PDF: строки страницы склеиваются в абзацы; перенос со знаком «-» в конце строки убирается.
    private static func pdfParagraphs(_ url: URL) -> [String] {
        guard let doc = PDFDocument(url: url) else { return [] }
        var out: [String] = []
        var current = ""
        func flush() {
            let t = current.trimmingCharacters(in: .whitespaces)
            if !t.isEmpty { out.append(t) }
            current = ""
        }
        for i in 0..<doc.pageCount {
            guard let text = doc.page(at: i)?.string else { continue }
            for raw in text.components(separatedBy: .newlines) {
                let line = raw.trimmingCharacters(in: .whitespaces)
                if line.isEmpty { flush(); continue }
                if current.hasSuffix("-") {
                    current.removeLast()
                    current += line
                } else {
                    current += (current.isEmpty ? "" : " ") + line
                }
                if let last = line.last, ".!?…\"»”".contains(last), line.count < 60 { flush() }
            }
            flush()
        }
        return out
    }
}
