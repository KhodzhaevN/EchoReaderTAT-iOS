import Foundation

/// Параметры из onnx/tts.json.
struct TTSConfig: Equatable {
    var sampleRate: Int
    var baseChunkSize: Int
    var chunkCompressFactor: Int
    var latentDim: Int

    static func parse(_ data: Data) throws -> TTSConfig {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let ae = root["ae"] as? [String: Any], let ttl = root["ttl"] as? [String: Any],
              let sr = (ae["sample_rate"] as? NSNumber)?.intValue,
              let base = (ae["base_chunk_size"] as? NSNumber)?.intValue,
              let ccf = (ttl["chunk_compress_factor"] as? NSNumber)?.intValue,
              let ldim = (ttl["latent_dim"] as? NSNumber)?.intValue
        else { throw EngineError.badModelFile("tts.json") }
        return TTSConfig(sampleRate: sr, baseChunkSize: base, chunkCompressFactor: ccf, latentDim: ldim)
    }
}

/// Голос: два вектора стиля из voice_styles/*.json (вложенные списки или плоский список + dims).
struct VoiceStyle {
    var ttl: Tensor
    var dp: Tensor

    static func parse(_ data: Data) throws -> VoiceStyle {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let ttl = root["style_ttl"] as? [String: Any], let dp = root["style_dp"] as? [String: Any]
        else { throw EngineError.badModelFile("голос: нет style_ttl / style_dp") }
        return VoiceStyle(ttl: try component(ttl, "style_ttl"), dp: try component(dp, "style_dp"))
    }

    private static func component(_ c: [String: Any], _ name: String) throws -> Tensor {
        guard let dims = (c["dims"] as? [NSNumber])?.map({ $0.intValue }), let data = c["data"] else {
            throw EngineError.badModelFile("голос: в \(name) нет dims или data")
        }
        var out: [Float] = []
        func walk(_ v: Any) -> Bool {
            if let n = v as? NSNumber { out.append(n.floatValue); return true }
            if let a = v as? [Any] { return a.allSatisfy(walk) }
            return false
        }
        guard walk(data), dims.reduce(1, *) == out.count else {
            throw EngineError.badModelFile("голос: в \(name) \(out.count) чисел, а форма \(dims)")
        }
        return .float(dims, out)
    }
}

/// Supertonic 3: текст → звук 44,1 кГц. Перенос `Supertonic.__call__` из официального пакета (MIT).
final class SupertonicCore {
    static let minSpeed: Float = 0.7, maxSpeed: Float = 2.0

    let config: TTSConfig
    let indexer: [Int]
    private let durationModel: TensorModel
    private let textEncoder: TensorModel
    private let vectorEstimator: TensorModel
    private let vocoder: TensorModel

    init(config: TTSConfig, indexer: [Int], duration: TensorModel, textEncoder: TensorModel,
         vectorEstimator: TensorModel, vocoder: TensorModel) {
        self.config = config
        self.indexer = indexer
        self.durationModel = duration
        self.textEncoder = textEncoder
        self.vectorEstimator = vectorEstimator
        self.vocoder = vocoder
    }

    static func parseIndexer(_ data: Data) throws -> [Int] {
        guard let a = try JSONSerialization.jsonObject(with: data) as? [NSNumber], !a.isEmpty else {
            throw EngineError.badModelFile("unicode_indexer.json")
        }
        return a.map { $0.intValue }
    }

    /// Один фрагмент (до ~300 символов). `cancelled` проверяется между шагами — чтобы быстро остановиться.
    func synthesizeChunk(_ text: String, lang: String, style: VoiceStyle, steps: Int, speed: Float,
                         rng: inout NormalRandom, cancelled: () -> Bool = { false }) throws -> [Float] {
        let prepared = TextPrep.prepare(text, lang: lang)
        let ids = TextPrep.ids(prepared, indexer: indexer)
        let n = ids.count
        let textIds = Tensor.int64([1, n], ids)
        let textMask = Tensor.float([1, 1, n], [Float](repeating: 1, count: n))

        // 1. Длительность (секунды)
        let durOut = try durationModel.run(["text_ids": textIds, "style_dp": style.dp, "text_mask": textMask])
        guard let rawDur = durOut.first?.floats.first, rawDur.isFinite, rawDur > 0 else {
            throw EngineError.badOutput("длительность \(durOut.first?.floats.first ?? .nan)")
        }
        let speed = min(max(speed, Self.minSpeed), Self.maxSpeed)
        let duration = rawDur / speed

        // 2. Текст → вектор
        let encOut = try textEncoder.run(["text_ids": textIds, "style_ttl": style.ttl, "text_mask": textMask])
        guard let textEmb = encOut.first else { throw EngineError.badOutput("text_encoder") }

        // 3. Шум нужной длины, маска
        let wavLen = Int(duration * Float(config.sampleRate))
        let chunk = config.baseChunkSize * config.chunkCompressFactor
        let latentLen = max(1, (wavLen + chunk - 1) / chunk)
        let latentDim = config.latentDim * config.chunkCompressFactor
        var latent = [Float](repeating: 0, count: latentDim * latentLen)
        for i in latent.indices { latent[i] = rng.next() }
        let latentMask = Tensor.float([1, 1, latentLen], [Float](repeating: 1, count: latentLen))
        var xt = Tensor.float([1, latentDim, latentLen], latent)

        // 4. Шаги расшумления
        let total = Tensor.float([1], [Float(steps)])
        for step in 0..<steps {
            if cancelled() { throw EngineError.cancelled }
            let out = try vectorEstimator.run([
                "noisy_latent": xt, "text_emb": textEmb, "style_ttl": style.ttl, "text_mask": textMask,
                "latent_mask": latentMask, "current_step": .float([1], [Float(step)]), "total_step": total,
            ])
            guard let next = out.first, next.count == xt.count else {
                throw EngineError.badOutput("vector_estimator, шаг \(step)")
            }
            xt = next
        }
        if cancelled() { throw EngineError.cancelled }

        // 5. Вокодер; звук обрезаем по предсказанной длительности
        let wavOut = try vocoder.run(["latent": xt])
        guard let wav = wavOut.first?.floats, !wav.isEmpty else { throw EngineError.badOutput("vocoder") }
        return Array(wav.prefix(min(wav.count, max(wavLen, 1))))
    }

    /// Предложение любой длины: делим на фрагменты и склеиваем через тишину (как в официальном пакете).
    func synthesize(_ text: String, lang: String, style: VoiceStyle, steps: Int, speed: Float,
                    silence: Float = 0.3, rng: inout NormalRandom,
                    cancelled: () -> Bool = { false }) throws -> [Float] {
        let parts = Chunker.chunks(text, maxLength: lang == "ko" ? 120 : 300).filter(TextPrep.isSpeakable)
        var out: [Float] = []
        let gap = [Float](repeating: 0, count: Int(silence * Float(config.sampleRate)))
        for (i, part) in parts.enumerated() {
            if i > 0 { out += gap }
            out += try synthesizeChunk(part, lang: lang, style: style, steps: steps, speed: speed,
                                       rng: &rng, cancelled: cancelled)
        }
        return out
    }
}
