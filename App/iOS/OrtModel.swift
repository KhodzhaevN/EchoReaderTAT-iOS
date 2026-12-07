import Foundation
#if canImport(OnnxRuntimeBindings)
import OnnxRuntimeBindings
#else
import onnxruntime_objc
#endif

/// ONNX-модель на ONNX Runtime (процессор iPhone). Реализует TensorModel из ядра.
final class OrtModel: TensorModel {
    private let session: ORTSession
    private let outputNames: [String]

    init(env: ORTEnv, path: String, threads: Int) throws {
        let options = try ORTSessionOptions()
        try options.setIntraOpNumThreads(Int32(threads))
        try options.setGraphOptimizationLevel(.all)
        session = try ORTSession(env: env, modelPath: path, sessionOptions: options)
        outputNames = try session.outputNames()
    }

    func run(_ inputs: [String: Tensor]) throws -> [Tensor] {
        var values: [String: ORTValue] = [:]
        for (name, t) in inputs { values[name] = try Self.value(t) }
        let out = try session.run(withInputs: values, outputNames: Set(outputNames), runOptions: nil)
        return try outputNames.map { name in
            guard let v = out[name] else { throw EngineError.badOutput("нет выхода \(name)") }
            return try Self.tensor(v)
        }
    }

    private static func value(_ t: Tensor) throws -> ORTValue {
        let shape = t.shape.map { NSNumber(value: $0) }
        if t.isInt {
            let data = t.ints.withUnsafeBytes { NSMutableData(bytes: $0.baseAddress!, length: $0.count) }
            return try ORTValue(tensorData: data, elementType: .int64, shape: shape)
        }
        let data = t.floats.withUnsafeBytes { NSMutableData(bytes: $0.baseAddress!, length: $0.count) }
        return try ORTValue(tensorData: data, elementType: .float, shape: shape)
    }

    private static func tensor(_ v: ORTValue) throws -> Tensor {
        let info = try v.tensorTypeAndShapeInfo()
        let shape = info.shape.map { $0.intValue }
        let data = try v.tensorData() as Data
        switch info.elementType {
        case .float:
            var a = [Float](repeating: 0, count: data.count / MemoryLayout<Float>.size)
            _ = a.withUnsafeMutableBytes { data.copyBytes(to: $0) }
            return Tensor(shape: shape, floats: a)
        case .int64:
            var a = [Int64](repeating: 0, count: data.count / MemoryLayout<Int64>.size)
            _ = a.withUnsafeMutableBytes { data.copyBytes(to: $0) }
            return Tensor(shape: shape, ints: a, isInt: true)
        default:
            throw EngineError.badOutput("тип данных \(info.elementType.rawValue)")
        }
    }
}

/// Голосовой движок: четыре модели Supertonic 3 + голоса. Работает в своём потоке (actor),
/// чтобы интерфейс не подвисал во время озвучки.
actor TTSEngine {
    static let shared = TTSEngine()

    private var core: SupertonicCore?
    private var styles: [String: VoiceStyle] = [:]
    private var rng = NormalRandom()
    private(set) var sampleRate = 44100

    static var modelDir: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("supertonic-3", isDirectory: true)
    }

    var isLoaded: Bool { core != nil }

    func load() throws {
        guard core == nil else { return }
        let dir = Self.modelDir.appendingPathComponent("onnx")
        let config = try TTSConfig.parse(Data(contentsOf: dir.appendingPathComponent("tts.json")))
        let indexer = try SupertonicCore.parseIndexer(Data(contentsOf: dir.appendingPathComponent("unicode_indexer.json")))
        let env = try ORTEnv(loggingLevel: .warning)
        let threads = max(2, min(4, ProcessInfo.processInfo.activeProcessorCount))
        func model(_ name: String) throws -> OrtModel {
            try OrtModel(env: env, path: dir.appendingPathComponent(name).path, threads: threads)
        }
        core = SupertonicCore(config: config, indexer: indexer,
                              duration: try model("duration_predictor.onnx"),
                              textEncoder: try model("text_encoder.onnx"),
                              vectorEstimator: try model("vector_estimator.onnx"),
                              vocoder: try model("vocoder.onnx"))
        sampleRate = config.sampleRate
    }

    func unload() {
        core = nil
        styles = [:]
    }

    private func style(_ id: String) throws -> VoiceStyle {
        if let s = styles[id] { return s }
        let url = Self.modelDir.appendingPathComponent("voice_styles/\(id).json")
        let s = try VoiceStyle.parse(Data(contentsOf: url))
        styles[id] = s
        return s
    }

    /// Текст → звук. Отмена задачи (Task.cancel) останавливает синтез между шагами.
    func synthesize(_ text: String, lang: String, voice: String, speed: Float, steps: Int) throws -> [Float] {
        try load()
        guard let core = core else { throw EngineError.badModelFile("модель не загружена") }
        let st = try style(voice)
        return try core.synthesize(text, lang: lang, style: st, steps: steps, speed: speed, rng: &rng,
                                   cancelled: { Task.isCancelled })
    }
}
