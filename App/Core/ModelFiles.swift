import Foundation

/// Файлы голосовой модели Supertonic 3 (Supertone, лицензия OpenRAIL-M). Скачиваются при первом
/// запуске и не входят в приложение. Версия закреплена той же, что проверена в официальном пакете.
enum ModelFiles {
    static let repo = "Supertone/supertonic-3"
    static let revision = "724fb5abbf5502583fb520898d45929e62f02c0b"
    /// Основной адрес и зеркало — если основной недоступен.
    static let hosts = ["https://huggingface.co", "https://hf-mirror.com"]

    static let onnx = ["tts.json", "unicode_indexer.json", "duration_predictor.onnx", "text_encoder.onnx",
                       "vector_estimator.onnx", "vocoder.onnx"]

    struct Voice: Identifiable, Hashable {
        let id: String       // F1 … M5
        let title: String
    }

    static let voices: [Voice] = [
        Voice(id: "F1", title: "Женский 1"), Voice(id: "F2", title: "Женский 2"), Voice(id: "F3", title: "Женский 3"),
        Voice(id: "F4", title: "Женский 4"), Voice(id: "F5", title: "Женский 5"),
        Voice(id: "M1", title: "Мужской 1"), Voice(id: "M2", title: "Мужской 2"), Voice(id: "M3", title: "Мужской 3"),
        Voice(id: "M4", title: "Мужской 4"), Voice(id: "M5", title: "Мужской 5"),
    ]
    static let defaultVoice = "F1"

    /// Путь внутри репозитория → путь в папке приложения.
    static var all: [String] {
        onnx.map { "onnx/" + $0 } + voices.map { "voice_styles/\($0.id).json" }
    }

    static func url(host: String, path: String) -> URL {
        URL(string: "\(host)/\(repo)/resolve/\(revision)/\(path)")!
    }

    static func missing(in dir: URL) -> [String] {
        all.filter { p in
            let f = dir.appendingPathComponent(p)
            guard let size = (try? FileManager.default.attributesOfItem(atPath: f.path))?[.size] as? NSNumber else { return true }
            return size.intValue == 0
        }
    }
}
