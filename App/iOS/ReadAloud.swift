import AVFoundation
import Foundation
import MediaPlayer

/// Настройки голоса — общие для чтения и озвучки слов.
struct VoiceSettings: Equatable {
    var voice: String
    var speed: Float
    var steps: Int
}

/// Чтение вслух: предложение за предложением, следующее готовится, пока звучит текущее.
/// Повтор фразы: выкл → повтор → медленный повтор (×0,75), как в Android-версии.
@MainActor
final class ReadAloud: ObservableObject {
    enum RepeatMode: Int, CaseIterable { case off, loop, slow }

    @Published private(set) var current: Int?
    @Published private(set) var isPlaying = false
    @Published private(set) var isPreparing = false
    @Published var repeatMode: RepeatMode = .off
    @Published var errorText: String?

    var sentences: [String] = []
    var language = "en"
    var title = ""
    /// Какая книга сейчас загружена в плеер.
    var bookID: UUID?
    /// Настройки берутся заново при каждом предложении — смена голоса/скорости сразу слышна.
    var settingsProvider: @MainActor () -> VoiceSettings = { VoiceSettings(voice: ModelFiles.defaultVoice, speed: 1, steps: 8) }
    var settings: VoiceSettings { settingsProvider() }
    /// Позиция для сохранения закладки.
    var onPosition: (@MainActor (Int) -> Void)?

    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private var format: AVAudioFormat?
    private var loop: Task<Void, Never>?
    private var cache: (index: Int, speed: Float, wav: [Float])?

    init() {
        engine.attach(node)
        setupRemote()
    }

    // MARK: управление

    func play(from index: Int) {
        guard index >= 0, index < sentences.count else { return }
        stop()
        current = index
        isPlaying = true
        loop = Task { [weak self] in await self?.run(from: index) }
    }

    /// Открыть книгу в плеере (без запуска чтения).
    func load(book: UUID, title: String, sentences: [String], language: String, position: Int) {
        guard bookID != book else { return }
        stop()
        bookID = book
        self.title = title
        self.sentences = sentences
        self.language = language
        cache = nil
        current = min(max(position, 0), max(sentences.count - 1, 0))
    }

    /// Перейти к предложению без чтения (или перезапустить чтение с него).
    func select(_ index: Int) {
        if isPlaying { play(from: index) } else { current = index }
    }

    func toggle() {
        if isPlaying { stop() } else { play(from: current ?? 0) }
    }

    func stop() {
        loop?.cancel()
        loop = nil
        node.stop()
        isPlaying = false
        isPreparing = false
        updateNowPlaying()
    }

    func next() { play(from: min((current ?? -1) + 1, sentences.count - 1)) }
    func previous() { play(from: max((current ?? 1) - 1, 0)) }

    func cycleRepeat() {
        repeatMode = RepeatMode(rawValue: (repeatMode.rawValue + 1) % RepeatMode.allCases.count) ?? .off
    }

    /// Озвучить отдельное слово или фразу (из карточки слова). Чтение книги при этом останавливается.
    func say(_ text: String, slow: Bool = false, lang: String? = nil) {
        let wasCurrent = current
        stop()
        current = wasCurrent
        isPreparing = true
        let s = settings
        let lang = lang ?? language
        loop = Task { [weak self] in
            do {
                let wav = try await TTSEngine.shared.synthesize(text, lang: lang, voice: s.voice,
                                                               speed: slow ? s.speed * 0.8 : s.speed, steps: s.steps)
                guard let self = self, !Task.isCancelled else { return }
                self.isPreparing = false
                await self.playBuffer(wav)
            } catch {
                self?.fail(error)
            }
        }
    }

    // MARK: цикл чтения

    private func run(from start: Int) async {
        var i = start
        var prefetch: Task<[Float], Error>? = nil
        while i < sentences.count, !Task.isCancelled {
            let speed = repeatMode == .slow ? settings.speed * 0.75 : settings.speed
            let wav: [Float]
            do {
                if let c = cache, c.index == i, c.speed == speed {
                    wav = c.wav
                } else if let p = prefetch, repeatMode == .off {
                    isPreparing = true
                    wav = try await Self.value(of: p)
                } else {
                    isPreparing = true
                    wav = try await Self.value(of: synth(i, speed: speed))
                }
            } catch {
                if !Task.isCancelled { fail(error) }
                break
            }
            prefetch = nil
            isPreparing = false
            cache = (i, speed, wav)
            current = i
            onPosition?(i)
            updateNowPlaying()

            // пока звучит это предложение — готовим следующее
            if repeatMode == .off, i + 1 < sentences.count {
                prefetch = synth(i + 1, speed: settings.speed)
            }
            await playBuffer(wav)
            if Task.isCancelled { break }
            if repeatMode == .off {
                i += 1
            } else {
                try? await Task.sleep(nanoseconds: 700_000_000)   // пауза перед повтором
            }
        }
        prefetch?.cancel()
        if !Task.isCancelled {
            isPlaying = false
            isPreparing = false
            updateNowPlaying()
        }
    }

    /// Дождаться озвучки; если чтение остановили — остановить и её (иначе движок занят зря).
    private static func value(of task: Task<[Float], Error>) async throws -> [Float] {
        try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }

    private func synth(_ index: Int, speed: Float) -> Task<[Float], Error> {
        let text = sentences[index], lang = language, s = settings
        return Task.detached(priority: .userInitiated) {
            try await TTSEngine.shared.synthesize(text, lang: lang, voice: s.voice, speed: speed, steps: s.steps)
        }
    }

    private func fail(_ error: Error) {
        isPlaying = false
        isPreparing = false
        if case EngineError.cancelled = error { return }
        errorText = "Не получилось озвучить: \(error.localizedDescription)"
    }

    // MARK: звук

    private func ensureEngine() throws -> AVAudioFormat {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback, mode: .spokenAudio)
        try session.setActive(true)
        let rate = Double(44100)
        if format == nil {
            let f = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)!
            engine.connect(node, to: engine.mainMixerNode, format: f)
            format = f
        }
        if !engine.isRunning { try engine.start() }
        return format!
    }

    /// Проиграть и дождаться конца (или остановки).
    private func playBuffer(_ wav: [Float]) async {
        guard !wav.isEmpty else { return }
        do {
            let f = try ensureEngine()
            guard let buffer = AVAudioPCMBuffer(pcmFormat: f, frameCapacity: AVAudioFrameCount(wav.count)) else { return }
            buffer.frameLength = AVAudioFrameCount(wav.count)
            wav.withUnsafeBufferPointer { src in
                buffer.floatChannelData![0].update(from: src.baseAddress!, count: wav.count)
            }
            await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
                node.scheduleBuffer(buffer, at: nil, options: [], completionCallbackType: .dataPlayedBack) { _ in
                    c.resume()
                }
                node.play()
            }
        } catch {
            fail(error)
        }
    }

    // MARK: экран блокировки и наушники

    private func setupRemote() {
        let c = MPRemoteCommandCenter.shared()
        c.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.toggle() }
            return .success
        }
        c.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.stop() }
            return .success
        }
        c.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.toggle() }
            return .success
        }
        c.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.next() }
            return .success
        }
        c.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.previous() }
            return .success
        }
    }

    private func updateNowPlaying() {
        var info: [String: Any] = [MPMediaItemPropertyTitle: title.isEmpty ? "EchoReaderTAT" : title]
        if let i = current, i < sentences.count { info[MPMediaItemPropertyArtist] = sentences[i] }
        info[MPNowPlayingInfoPropertyPlaybackRate] = isPlaying ? 1.0 : 0.0
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }
}
