import SwiftUI
import Translation

/// Перевод встроенным переводчиком Apple (iOS 18): на устройстве, без интернета после того,
/// как язык скачан. Apple выдаёт сеанс перевода только внутри `.translationTask` у какого-то
/// экрана — поэтому запросы копятся здесь, а корневой экран их выполняет.
@MainActor
final class Translator: ObservableObject {
    @Published var configuration: TranslationSession.Configuration?

    private var pending: [(text: String, done: CheckedContinuation<String, Error>)] = []
    private var source: String?
    private var target = "ru"
    private var cache: [String: String] = [:]

    enum Failure: LocalizedError {
        case sameLanguage
        var errorDescription: String? { "Текст уже на языке перевода. Язык перевода меняется в настройках." }
    }

    /// `from` — язык книги (nil — определить самому), `to` — язык перевода из настроек.
    func translate(_ text: String, from: String?, to: String) async throws -> String {
        let key = "\(from ?? "?")>\(to)|\(text)"
        if let hit = cache[key] { return hit }
        if let from = from, from == to { throw Failure.sameLanguage }
        let result: String = try await withCheckedThrowingContinuation { c in
            pending.append((text, c))
            if configuration == nil || source != from || target != to {
                source = from
                target = to
                configuration = TranslationSession.Configuration(
                    source: from.map { Locale.Language(identifier: $0) },
                    target: Locale.Language(identifier: to))
            } else {
                configuration?.invalidate()   // тот же язык — просим новый сеанс
            }
        }
        cache[key] = result
        return result
    }

    /// Вызывается из `.translationTask` корневого экрана.
    func process(_ session: TranslationSession) async {
        while !pending.isEmpty {
            let job = pending.removeFirst()
            do {
                let response = try await session.translate(job.text)
                job.done.resume(returning: response.targetText)
            } catch {
                job.done.resume(throwing: error)
            }
        }
    }
}

extension View {
    /// Подключить переводчик к экрану (один раз, на корневом экране).
    func translationHost(_ translator: Translator) -> some View {
        translationTask(translator.configuration) { session in
            await translator.process(session)
        }
    }
}
