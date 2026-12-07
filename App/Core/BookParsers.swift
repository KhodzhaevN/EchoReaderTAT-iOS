import Foundation

/// Текст книги, разобранный на абзацы и предложения. Хранится рядом с файлом книги в JSON,
/// чтобы второй раз книга открывалась мгновенно.
struct BookText: Codable, Equatable {
    var title: String
    var language: String
    /// абзацы → предложения
    var paragraphs: [[String]]

    var sentenceCount: Int { paragraphs.reduce(0) { $0 + $1.count } }

    /// Плоский список предложений с номером абзаца — для плеера.
    func flat() -> [(paragraph: Int, text: String)] {
        var out: [(Int, String)] = []
        for (p, ss) in paragraphs.enumerated() { for s in ss { out.append((p, s)) } }
        return out
    }
}

enum BookFormat: String, Codable {
    case txt, epub, fb2, pdf

    static func from(fileName: String) -> BookFormat? {
        switch (fileName as NSString).pathExtension.lowercased() {
        case "txt", "text": return .txt
        case "epub": return .epub
        case "fb2": return .fb2
        case "pdf": return .pdf
        default: return nil
        }
    }
}

enum BookError: LocalizedError {
    case unsupported(String), unreadable(String), empty

    var errorDescription: String? {
        switch self {
        case .unsupported(let e): return "Формат «\(e)» не поддерживается. Подойдут TXT, EPUB, FB2 и PDF."
        case .unreadable(let why): return "Не получилось прочитать книгу: \(why)"
        case .empty: return "В файле не нашлось текста."
        }
    }
}

enum BookParsers {
    // MARK: кодировки

    /// UTF-8 (с BOM или без), затем Windows-1251 (русские TXT/FB2), затем Latin-1.
    static func decode(_ data: Data, declared: String? = nil) -> String {
        var d = data
        if d.starts(with: [0xEF, 0xBB, 0xBF]) { d = d.dropFirst(3) }
        if let enc = declared?.lowercased() {
            if enc.contains("1251"), let s = String(data: d, encoding: .windowsCP1251) { return s }
            if enc.contains("koi8"), let s = String(data: d, encoding: String.Encoding(rawValue: 0x80000A02)) { return s }
        }
        if let s = String(data: d, encoding: .utf8) { return s }
        if let s = String(data: d, encoding: .windowsCP1251) { return s }
        return String(decoding: d, as: UTF8.self)
    }

    /// Кодировка из XML-заголовка: <?xml version="1.0" encoding="windows-1251"?>
    static func xmlEncoding(_ data: Data) -> String? {
        let head = String(decoding: data.prefix(200), as: UTF8.self)
        guard let r = head.range(of: "encoding=[\"']([^\"']+)[\"']", options: .regularExpression) else { return nil }
        return String(head[r]).replacingOccurrences(of: "encoding=", with: "").trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
    }

    // MARK: HTML / XHTML → абзацы

    private static func re(_ p: String) -> NSRegularExpression {
        try! NSRegularExpression(pattern: p, options: [.caseInsensitive, .dotMatchesLineSeparators])
    }
    private static let dropBlocks = re("<(head|script|style)\\b.*?</\\1>")
    private static let comments = re("<!--.*?-->")
    private static let blockEnds = re("</(p|div|h[1-6]|li|tr|blockquote|section|title|subtitle|v|stanza|epigraph|cite)>|<br\\s*/?>|<empty-line\\s*/>")
    private static let tags = re("<[^>]+>")
    private static let numericEntity = try! NSRegularExpression(pattern: "&#(x?)([0-9a-fA-F]+);")
    private static let named: [String: String] = [
        "&amp;": "&", "&lt;": "<", "&gt;": ">", "&quot;": "\"", "&apos;": "'", "&nbsp;": " ",
        "&mdash;": "—", "&ndash;": "–", "&hellip;": "…", "&laquo;": "«", "&raquo;": "»",
        "&ldquo;": "“", "&rdquo;": "”", "&lsquo;": "‘", "&rsquo;": "’", "&shy;": "",
    ]

    static func decodeEntities(_ s: String) -> String {
        var out = s
        let ns = NSRange(out.startIndex..., in: out)
        let matches = numericEntity.matches(in: out, range: ns).reversed()
        for m in matches {
            guard let whole = Range(m.range, in: out), let numR = Range(m.range(at: 2), in: out) else { continue }
            let hex = m.range(at: 1).length > 0
            if let v = UInt32(out[numR], radix: hex ? 16 : 10), let u = Unicode.Scalar(v) {
                out.replaceSubrange(whole, with: String(Character(u)))
            }
        }
        for (k, v) in named { out = out.replacingOccurrences(of: k, with: v) }
        return out
    }

    static func htmlParagraphs(_ html: String) -> [String] {
        var s = html
        for r in [comments, dropBlocks] { s = TextPrep.replace(r, in: s, with: " ") }
        s = TextPrep.replace(blockEnds, in: s, with: "\n")
        s = TextPrep.replace(tags, in: s, with: "")
        s = decodeEntities(s)
        return s.components(separatedBy: .newlines)
            .map { $0.replacingOccurrences(of: "\u{00A0}", with: " ")
                .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ") }
            .filter { TextPrep.isSpeakable($0) }
    }

    static func firstTag(_ name: String, in xml: String) -> String? {
        guard let r = xml.range(of: "<\(name)\\b[^>]*>(.*?)</\(name)>", options: [.regularExpression, .caseInsensitive]) else { return nil }
        let inner = String(xml[r]).replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
        let t = decodeEntities(inner).components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
        return t.isEmpty ? nil : t
    }

    // MARK: форматы

    static func txt(_ data: Data) -> [String] {
        Chunker.paragraphs(decode(data))
    }

    /// FB2: основное <body> (без примечаний), заголовок из <book-title>.
    static func fb2(_ data: Data) -> (title: String?, paragraphs: [String]) {
        let xml = decode(data, declared: xmlEncoding(data))
        let title = firstTag("book-title", in: xml)
        var body = xml
        if let start = xml.range(of: "<body", options: .caseInsensitive),
           let end = xml.range(of: "</body>", options: .caseInsensitive, range: start.upperBound..<xml.endIndex) {
            body = String(xml[start.lowerBound..<end.upperBound])
        }
        return (title, htmlParagraphs(body))
    }

    /// EPUB: META-INF/container.xml → OPF → порядок глав (spine) → текст глав.
    /// `read` достаёт файл из архива по пути внутри него.
    static func epub(read: (String) -> Data?) throws -> (title: String?, paragraphs: [String]) {
        guard let containerData = read("META-INF/container.xml") else { throw BookError.unreadable("нет container.xml") }
        let container = decode(containerData)
        guard let r = container.range(of: "full-path=\"([^\"]+)\"", options: .regularExpression) else {
            throw BookError.unreadable("нет пути к OPF")
        }
        let opfPath = String(container[r]).replacingOccurrences(of: "full-path=", with: "").trimmingCharacters(in: CharacterSet(charactersIn: "\""))
        guard let opfData = read(opfPath) else { throw BookError.unreadable("нет \(opfPath)") }
        let opf = decode(opfData)
        let base = (opfPath as NSString).deletingLastPathComponent

        var manifest: [String: String] = [:]
        let itemRe = try! NSRegularExpression(pattern: "<(?:\\w+:)?item\\b[^>]*>", options: .caseInsensitive)
        for m in itemRe.matches(in: opf, range: NSRange(opf.startIndex..., in: opf)) {
            guard let rr = Range(m.range, in: opf) else { continue }
            let tag = String(opf[rr])
            if let id = attr("id", tag), let href = attr("href", tag) { manifest[id] = href }
        }
        var order: [String] = []
        let refRe = try! NSRegularExpression(pattern: "<(?:\\w+:)?itemref\\b[^>]*>", options: .caseInsensitive)
        for m in refRe.matches(in: opf, range: NSRange(opf.startIndex..., in: opf)) {
            guard let rr = Range(m.range, in: opf), let idref = attr("idref", String(opf[rr])),
                  let href = manifest[idref] else { continue }
            order.append(href)
        }
        var paragraphs: [String] = []
        for href in order {
            let clean = (href.removingPercentEncoding ?? href).components(separatedBy: "#")[0]
            let path = normalize(base.isEmpty ? clean : base + "/" + clean)
            guard let d = read(path) else { continue }
            paragraphs += htmlParagraphs(decode(d, declared: xmlEncoding(d)))
        }
        return (firstTag("dc:title", in: opf) ?? firstTag("title", in: opf), paragraphs)
    }

    static func attr(_ name: String, _ tag: String) -> String? {
        guard let r = tag.range(of: "\\b\(name)\\s*=\\s*[\"']([^\"']*)[\"']", options: .regularExpression) else { return nil }
        let v = String(tag[r])
        guard let q = v.firstIndex(where: { $0 == "\"" || $0 == "'" }) else { return nil }
        return String(v[v.index(after: q)..<v.index(before: v.endIndex)])
    }

    /// «OEBPS/text/../images/x» → «OEBPS/images/x»
    static func normalize(_ path: String) -> String {
        var parts: [String] = []
        for p in path.split(separator: "/", omittingEmptySubsequences: true) {
            if p == "." { continue }
            if p == ".." { if !parts.isEmpty { parts.removeLast() }; continue }
            parts.append(String(p))
        }
        return parts.joined(separator: "/")
    }

    // MARK: сборка

    /// Абзацы → BookText. `split` режет абзац на предложения (на iPhone — NLTokenizer).
    static func build(title: String, language: String, paragraphs: [String],
                      split: (String) -> [String] = Chunker.sentences) throws -> BookText {
        let ps = paragraphs.map { split($0).filter(TextPrep.isSpeakable) }.filter { !$0.isEmpty }
        guard !ps.isEmpty else { throw BookError.empty }
        return BookText(title: title, language: language, paragraphs: ps)
    }
}
