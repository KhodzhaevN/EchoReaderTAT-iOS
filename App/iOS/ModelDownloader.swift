import Foundation

/// Скачивание голосовой модели при первом запуске: файл за файлом, с прогрессом,
/// с запасным зеркалом. Уже скачанные файлы повторно не качаются.
@MainActor
final class ModelDownloader: ObservableObject {
    enum State: Equatable {
        case checking, missing, downloading, ready
        case failed(String)
    }

    @Published var state: State = .checking
    @Published var fileIndex = 0
    @Published var fileCount = 0
    @Published var fileName = ""
    @Published var fileProgress: Double = 0
    @Published var downloadedMB: Double = 0

    private var task: Task<Void, Never>?

    init() { refresh() }

    func refresh() {
        state = ModelFiles.missing(in: TTSEngine.modelDir).isEmpty ? .ready : .missing
    }

    func start() {
        guard state != .downloading else { return }
        let missing = ModelFiles.missing(in: TTSEngine.modelDir)
        guard !missing.isEmpty else { state = .ready; return }
        state = .downloading
        fileCount = missing.count
        downloadedMB = 0
        task = Task {
            do {
                for (i, path) in missing.enumerated() {
                    fileIndex = i + 1
                    fileName = (path as NSString).lastPathComponent
                    fileProgress = 0
                    try await download(path)
                }
                excludeFromBackup()
                state = .ready
            } catch is CancellationError {
                state = .missing
            } catch {
                state = .failed(Self.explain(error))
            }
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
        state = .missing
    }

    func deleteModels() async {
        await TTSEngine.shared.unload()
        try? FileManager.default.removeItem(at: TTSEngine.modelDir)
        refresh()
    }

    static func sizeOnDisk() -> Int64 {
        guard let e = FileManager.default.enumerator(at: TTSEngine.modelDir, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total: Int64 = 0
        for case let url as URL in e {
            total += Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        return total
    }

    private func download(_ path: String) async throws {
        let target = TTSEngine.modelDir.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        var lastError: Error = URLError(.unknown)
        for host in ModelFiles.hosts {
            try Task.checkCancellation()
            do {
                let before = downloadedMB
                let tmp = try await FileDownload.run(ModelFiles.url(host: host, path: path)) { [weak self] written, total in
                    Task { @MainActor in
                        guard let self = self else { return }
                        self.fileProgress = total > 0 ? Double(written) / Double(total) : 0
                        self.downloadedMB = before + Double(written) / 1_048_576
                    }
                }
                try? FileManager.default.removeItem(at: target)
                try FileManager.default.moveItem(at: tmp, to: target)
                return
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                lastError = error
            }
        }
        throw lastError
    }

    private func excludeFromBackup() {
        var url = TTSEngine.modelDir
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }

    static func explain(_ error: Error) -> String {
        if let u = error as? URLError {
            switch u.code {
            case .notConnectedToInternet, .networkConnectionLost:
                return "Нет интернета. Подключитесь к Wi-Fi и попробуйте ещё раз."
            case .timedOut: return "Сервер долго не отвечает. Попробуйте ещё раз."
            default: break
            }
        }
        if case FileDownload.Failure.http(let code) = error {
            return "Сервер ответил ошибкой \(code). Попробуйте позже или включите VPN."
        }
        return error.localizedDescription
    }
}

/// Скачивание одного файла с прогрессом (делегат URLSession) в await-обёртке.
final class FileDownload: NSObject, URLSessionDownloadDelegate {
    enum Failure: Error { case http(Int) }

    private var continuation: CheckedContinuation<URL, Error>?
    private let progress: (Int64, Int64) -> Void
    private var result: Result<URL, Error>?

    private init(progress: @escaping (Int64, Int64) -> Void) { self.progress = progress }

    static func run(_ url: URL, progress: @escaping (Int64, Int64) -> Void) async throws -> URL {
        let d = FileDownload(progress: progress)
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 60
        config.waitsForConnectivity = false
        let session = URLSession(configuration: config, delegate: d, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let task = session.downloadTask(with: url)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<URL, Error>) in
                d.continuation = c
                task.resume()
            }
        } onCancel: {
            task.cancel()
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        progress(totalBytesWritten, totalBytesExpectedToWrite)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        let code = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 200
        guard code == 200 else { result = .failure(Failure.http(code)); return }
        // файл во временной папке удалится после возврата — переносим сразу
        let keep = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        do {
            try FileManager.default.moveItem(at: location, to: keep)
            result = .success(keep)
        } catch {
            result = .failure(error)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let r: Result<URL, Error>
        if let error = error {
            r = (error as? URLError)?.code == .cancelled ? .failure(CancellationError()) : .failure(error)
        } else {
            r = result ?? .failure(URLError(.badServerResponse))
        }
        continuation?.resume(with: r)
        continuation = nil
    }
}
