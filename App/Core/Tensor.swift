import Foundation

/// Простой тензор для обмена с моделями: форма + данные (float32 или int64).
/// Ядро не знает про ONNX Runtime — так его можно проверять тестами без iPhone.
struct Tensor {
    var shape: [Int]
    var floats: [Float] = []
    var ints: [Int64] = []
    var isInt: Bool = false

    static func float(_ shape: [Int], _ data: [Float]) -> Tensor {
        precondition(shape.reduce(1, *) == data.count, "форма \(shape) не совпадает с \(data.count) числами")
        return Tensor(shape: shape, floats: data)
    }

    static func int64(_ shape: [Int], _ data: [Int64]) -> Tensor {
        precondition(shape.reduce(1, *) == data.count, "форма \(shape) не совпадает с \(data.count) числами")
        return Tensor(shape: shape, ints: data, isInt: true)
    }

    var count: Int { shape.reduce(1, *) }
}

/// Одна ONNX-модель: входы по именам → выходы по порядку (как `session.run(None, …)` в Python).
protocol TensorModel: AnyObject {
    func run(_ inputs: [String: Tensor]) throws -> [Tensor]
}

enum EngineError: LocalizedError {
    case badModelFile(String)
    case badOutput(String)
    case cancelled

    var errorDescription: String? {
        switch self {
        case .badModelFile(let s): return "Файл модели повреждён: \(s)"
        case .badOutput(let s): return "Модель вернула неожиданный ответ: \(s)"
        case .cancelled: return "Отменено"
        }
    }
}

/// Генератор случайных чисел с нормальным распределением (Бокс — Мюллер).
/// В тестах — с фиксированным зерном, в приложении — системный.
struct NormalRandom {
    private var state: UInt64
    private var spare: Float?

    init(seed: UInt64? = nil) {
        if let seed = seed {
            state = seed == 0 ? 0x9E3779B97F4A7C15 : seed
        } else {
            var g = SystemRandomNumberGenerator()
            state = g.next() | 1
        }
    }

    private mutating func nextUInt() -> UInt64 {
        // xorshift64*
        state ^= state >> 12
        state ^= state << 25
        state ^= state >> 27
        return state &* 2685821657736338717
    }

    /// Равномерное в (0, 1].
    private mutating func uniform() -> Float {
        Float(nextUInt() >> 40 &+ 1) / Float(1 << 24)
    }

    mutating func next() -> Float {
        if let s = spare {
            spare = nil
            return s
        }
        let u1 = max(uniform(), 1e-7), u2 = uniform()
        let r = (-2 * log(u1)).squareRoot()
        let a = 2 * Float.pi * u2
        spare = r * sin(a)
        return r * cos(a)
    }
}
