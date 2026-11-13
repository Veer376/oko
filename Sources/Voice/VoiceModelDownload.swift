import Foundation

/// One transfer owns its persistent prefix and file handle. Delegate callbacks,
/// start and cancellation all run on the same serial queue; returning joins the
/// final write before another attempt may open the file.
final class VoiceModelDownload: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let queue = DispatchQueue(label: "app.oko.voice-download")
    private let destination: URL
    private let expectedBytes: Int64
    private let report: @Sendable (Int64) -> Void
    private var session: URLSession?
    private var task: URLSessionDataTask?
    private var handle: FileHandle?
    private var continuation: CheckedContinuation<URL, Error>?
    private var count: Int64 = 0
    private var cancelled = false
    private var failure: Error?

    private init(destination: URL, bytes: Int64, progress: @escaping @Sendable (Int64) -> Void) {
        self.destination = destination; expectedBytes = bytes; report = progress
    }

    static func download(_ url: URL, to destination: URL, bytes: Int64,
                         configuration: URLSessionConfiguration = .ephemeral,
                         progress: @escaping @Sendable (Int64) -> Void) async throws -> URL {
        let transfer = VoiceModelDownload(destination: destination, bytes: bytes, progress: progress)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                transfer.queue.async { transfer.start(url, configuration: configuration, continuation: continuation) }
            }
        } onCancel: {
            transfer.queue.async {
                transfer.cancelled = true
                transfer.task?.cancel()
            }
        }
    }

    static func savedBytes(at url: URL, expected: Int64) -> Int64 {
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? 0
        return size >= 0 && size <= expected ? size : 0
    }

    private func start(_ url: URL, configuration: URLSessionConfiguration,
                       continuation: CheckedContinuation<URL, Error>) {
        self.continuation = continuation
        do {
            guard !cancelled else { throw CancellationError() }
            guard url.scheme == "https", expectedBytes > 0 else { throw VoiceModelError.download }
            let files = FileManager.default
            try files.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            if !files.fileExists(atPath: destination.path) {
                guard files.createFile(atPath: destination.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
                    throw VoiceModelError.storage
                }
            }
            handle = try FileHandle(forWritingTo: destination)
            count = Self.savedBytes(at: destination, expected: expectedBytes)
            try handle?.truncate(atOffset: UInt64(count))
            try handle?.seekToEnd()
            report(count)
            if count == expectedBytes { finish(nil); return }
            var request = URLRequest(url: url)
            request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
            if count > 0 { request.setValue("bytes=\(count)-", forHTTPHeaderField: "Range") }
            configuration.httpCookieStorage = nil
            configuration.urlCredentialStorage = nil
            configuration.timeoutIntervalForRequest = 30
            let delegates = OperationQueue()
            delegates.maxConcurrentOperationCount = 1
            delegates.underlyingQueue = queue
            let session = URLSession(configuration: configuration, delegate: self, delegateQueue: delegates)
            self.session = session
            let task = session.dataTask(with: request)
            self.task = task
            task.resume()
        } catch is CancellationError { finish(CancellationError()) }
        catch let error as VoiceModelError { finish(error) }
        catch { finish(VoiceModelError.storage) }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        do {
            guard !cancelled else { throw CancellationError() }
            guard let http = response as? HTTPURLResponse, http.url?.scheme == "https" else { throw VoiceModelError.download }
            switch http.statusCode {
            case 200:
                if response.expectedContentLength >= 0, response.expectedContentLength != expectedBytes { throw VoiceModelError.download }
                // A server may ignore Range. Replace the prefix rather than
                // appending a second full file and pretending it resumed.
                if count > 0 { try handle?.truncate(atOffset: 0); try handle?.seek(toOffset: 0); count = 0; report(0) }
            case 206:
                let range = http.value(forHTTPHeaderField: "Content-Range") ?? ""
                let parts = range.split(whereSeparator: { $0 == " " || $0 == "-" || $0 == "/" })
                guard parts.count == 4, parts[0] == "bytes", Int64(parts[1]) == count,
                      let end = Int64(parts[2]), end >= count, end < expectedBytes,
                      Int64(parts[3]) == expectedBytes else { throw VoiceModelError.download }
            default: throw VoiceModelError.download
            }
            completionHandler(.allow)
        } catch { failure = error; completionHandler(.cancel) }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard continuation != nil, failure == nil, !cancelled else { return }
        do {
            guard Int64(data.count) <= expectedBytes - count else { throw VoiceModelError.integrity }
            try handle?.write(contentsOf: data)
            let old = count; count += Int64(data.count)
            if count == expectedBytes || count / 1_048_576 > old / 1_048_576 { report(count) }
        } catch { failure = (error as? VoiceModelError) ?? VoiceModelError.storage; dataTask.cancel() }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let result: Error? = cancelled ? CancellationError() : (failure ?? error)
        finish(result ?? (count == expectedBytes ? nil : VoiceModelError.download))
    }

    private func finish(_ error: Error?) {
        guard let continuation else { return }
        var error = error
        do { try handle?.synchronize() } catch _ { error = error ?? VoiceModelError.storage }
        do { try handle?.close() } catch _ { error = error ?? VoiceModelError.storage }
        handle = nil; self.continuation = nil; task = nil
        session?.finishTasksAndInvalidate(); session = nil
        if let error { continuation.resume(throwing: error) }
        else { report(count); continuation.resume(returning: destination) }
    }
}
