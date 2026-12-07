import Foundation
import SwiftUI

/// Состояние приложения: полка, словарик, настройки. Всё хранится в JSON и UserDefaults.
@MainActor
final class AppModel: ObservableObject {
    @Published var books: [BookEntry] = []
    @Published var vocab: [VocabItem] = []
    @Published var importing = false
    @Published var message: String?

    // настройки
    @AppStorage("voice") var voice = ModelFiles.defaultVoice
    @AppStorage("speed") var speed = 1.0
    @AppStorage("steps") var steps = 8
    @AppStorage("targetLanguage") var targetLanguage = "ru"
    @AppStorage("fontSize") var fontSize = 19.0

    let reader = ReadAloud()
    let translator = Translator()
    let downloader = ModelDownloader()

    private let bookStore: JSONStore<[BookEntry]>
    private let vocabStore: JSONStore<[VocabItem]>
    private var saveTask: Task<Void, Never>?

    init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        bookStore = JSONStore(url: docs.appendingPathComponent("library.json"))
        vocabStore = JSONStore(url: docs.appendingPathComponent("vocabulary.json"))
        books = bookStore.load(default: [])
        vocab = vocabStore.load(default: [])
        reader.settingsProvider = { [unowned self] in self.voiceSettings }
    }

    var voiceSettings: VoiceSettings {
        VoiceSettings(voice: voice, speed: Float(speed), steps: steps)
    }

    // MARK: книги

    func importBooks(_ urls: [URL]) {
        importing = true
        Task {
            var added = 0
            var errors: [String] = []
            for url in urls {
                do {
                    let entry = try await Task.detached(priority: .userInitiated) {
                        try BookImporter.importBook(from: url)
                    }.value
                    books.insert(entry, at: 0)
                    added += 1
                } catch {
                    errors.append("\(url.lastPathComponent): \(error.localizedDescription)")
                }
            }
            saveBooks()
            importing = false
            if !errors.isEmpty { message = errors.joined(separator: "\n") }
        }
    }

    func delete(_ book: BookEntry) {
        if reader.title == book.title { reader.stop() }
        BookImporter.delete(book)
        books.removeAll { $0.id == book.id }
        saveBooks()
    }

    func opened(_ book: BookEntry) {
        guard let i = books.firstIndex(where: { $0.id == book.id }) else { return }
        books[i].opened = Date()
        let b = books.remove(at: i)
        books.insert(b, at: 0)
        saveBooks()
    }

    /// Закладка: сохраняется не чаще раза в пару секунд.
    func setPosition(_ book: BookEntry, _ position: Int) {
        guard let i = books.firstIndex(where: { $0.id == book.id }), books[i].position != position else { return }
        books[i].position = position
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            if !Task.isCancelled { saveBooks() }
        }
    }

    func saveBooks() {
        do { try bookStore.save(books) } catch { message = "Не удалось сохранить полку: \(error.localizedDescription)" }
    }

    // MARK: словарик

    @discardableResult
    func addToVocab(_ item: VocabItem) -> Bool {
        let new = Vocabulary.add(item, to: &vocab)
        saveVocab()
        return new
    }

    func has(_ text: String) -> Bool {
        vocab.contains { $0.text.lowercased() == text.lowercased() }
    }

    func deleteVocab(at offsets: IndexSet, in list: [VocabItem]) {
        let ids = Set(offsets.map { list[$0].id })
        vocab.removeAll { ids.contains($0.id) }
        saveVocab()
    }

    func importVocab(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else { message = "Не удалось открыть файл"; return }
        let items = Vocabulary.parseTSV(BookParsers.decode(data))
        var added = 0
        for item in items.reversed() where Vocabulary.add(item, to: &vocab) { added += 1 }
        saveVocab()
        message = "Добавлено слов: \(added) из \(items.count)"
    }

    func exportVocabFile() -> URL? {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("EchoReaderTAT-словарик.tsv")
        do {
            try Vocabulary.tsv(vocab).write(to: url, atomically: true, encoding: .utf8)
            return url
        } catch {
            message = "Не удалось выгрузить: \(error.localizedDescription)"
            return nil
        }
    }

    func saveVocab() {
        do { try vocabStore.save(vocab) } catch { message = "Не удалось сохранить словарик: \(error.localizedDescription)" }
    }

    // MARK: перевод

    func translate(_ text: String, from language: String?) async -> Result<String, Error> {
        do {
            return .success(try await translator.translate(text, from: language, to: targetLanguage))
        } catch {
            return .failure(error)
        }
    }
}

/// Языки перевода в настройках.
enum TargetLanguages {
    static let all: [(code: String, name: String)] = [
        ("ru", "Русский"), ("uk", "Украинский"), ("en", "Английский"), ("de", "Немецкий"),
        ("fr", "Французский"), ("es", "Испанский"), ("it", "Итальянский"), ("tr", "Турецкий"),
    ]
}
