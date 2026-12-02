import Foundation

@MainActor protocol QueuedOriginalDownloading {
    func download(post: Post, task: NativeQueuedTask, context: MediaRequestContext, progress: @escaping @Sendable (Double) -> Void) async throws -> URL
}

@MainActor struct QueuedOriginalDownloader: QueuedOriginalDownloading {
    let files: TaskFileStorage
    func download(post: Post, task: NativeQueuedTask, context: MediaRequestContext, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        guard let source = post.fileURL, let request = context.apply(to: URLRequest(url: source)) else { throw NativeTaskError.missingFile }
        let destination = try files.destination(task: task)
        let transfer = OriginalDownloadBridge(context: context, destination: destination, progress: progress)
        do {
            let file = try await withTaskCancellationHandler { try await transfer.start(request) } onCancel: { transfer.cancel() }
            try Task.checkCancellation(); return file
        } catch { files.remove(destination); throw error }
    }
}

/// URLSession owns the callback queue. The lock protects completion/cancellation
/// and the download handle; files are moved while the delegate temporary URL is valid.
private final class OriginalDownloadBridge: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    let context: MediaRequestContext
    let destination: URL
    let progress: @Sendable (Double) -> Void
    private let lock = NSLock()
    private var continuation: CheckedContinuation<URL, Error>?
    private var task: URLSessionDownloadTask?
    private var session: URLSession?
    private var cancelled = false
    private var outcome: Result<URL, Error>?
    init(context: MediaRequestContext, destination: URL, progress: @escaping @Sendable (Double) -> Void) {
        self.context = context; self.destination = destination; self.progress = progress
    }
    func start(_ request: URLRequest) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            let config = URLSessionConfiguration.ephemeral
            config.httpCookieStorage = nil; config.httpShouldSetCookies = false; config.urlCredentialStorage = nil; config.urlCache = nil
            let session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
            let task = session.downloadTask(with: request)
            lock.lock()
            self.continuation = continuation; self.session = session; self.task = task
            let cancelled = cancelled
            lock.unlock()
            if cancelled { task.cancel(); finish(.failure(CancellationError())) }
            else { task.resume() }
        }
    }
    func cancel() {
        lock.lock(); cancelled = true; let task = task; lock.unlock()
        task?.cancel()
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(context.apply(to: request))
    }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard totalBytesExpectedToWrite > 0 else { return }
        progress(min(1, max(0, Double(totalBytesWritten) / Double(totalBytesExpectedToWrite))))
    }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        let result: Result<URL, Error>
        do {
            guard let response = downloadTask.response as? HTTPURLResponse else { throw NativeTaskError.network }
            guard response.statusCode == 200 else {
                switch response.statusCode {
                case 401: throw NativeTaskError.authentication
                case 403 where response.value(forHTTPHeaderField: "cf-mitigated")?.lowercased() == "challenge": throw NativeTaskError.challenge
                case 403: throw NativeTaskError.forbidden
                case 404: throw NativeTaskError.missingFile
                case 429: throw NativeTaskError.rateLimited
                default: throw NativeTaskError.network
                }
            }
            let size = (try FileManager.default.attributesOfItem(atPath: location.path)[.size] as? NSNumber)?.int64Value ?? 0
            guard size > 0 else { throw NativeTaskError.missingFile }
            if response.expectedContentLength > 0, response.value(forHTTPHeaderField: "Content-Encoding") == nil, size != response.expectedContentLength { throw NativeTaskError.network }
            lock.lock(); let cancelled = cancelled; lock.unlock()
            guard !cancelled else { throw CancellationError() }
            if FileManager.default.fileExists(atPath: destination.path) { try FileManager.default.removeItem(at: destination) }
            try FileManager.default.moveItem(at: location, to: destination)
            result = .success(destination)
        } catch { result = .failure(error) }
        lock.lock(); outcome = result; lock.unlock()
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock(); let outcome = outcome, cancelled = cancelled; lock.unlock()
        if cancelled { finish(.failure(CancellationError())) }
        else if let error { finish(.failure(error)) }
        else { finish(outcome ?? .failure(NativeTaskError.missingFile)) }
    }
    private func finish(_ result: Result<URL, Error>) {
        lock.lock()
        guard let continuation else { lock.unlock(); return }
        self.continuation = nil; task = nil
        let session = session; self.session = nil; lock.unlock()
        session?.invalidateAndCancel(); continuation.resume(with: result)
    }
}
