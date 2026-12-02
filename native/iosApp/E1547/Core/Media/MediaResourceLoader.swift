import AVFoundation
import Foundation
import OSLog
import UniformTypeIdentifiers

/// AVFoundation's documented resource-loader boundary supplies scoped headers
/// without private AVURLAsset options. All state and loading requests belong to
/// one serial queue; URLSession delegates run on that same queue.
final class MediaResourceLoader: NSObject, AVAssetResourceLoaderDelegate, URLSessionDataDelegate, @unchecked Sendable {
    private let queue = DispatchQueue(label: "me.alexsyw.e1547.media-resource")
    private let context: MediaRequestContext
    private let originalURL: URL
    private var session: URLSession?
    private var requests: [Int: Loading] = [:]
    private var closed = false
    private let logger = Logger(subsystem: "me.alexsyw.e1547", category: "media-resource")

    private final class Loading {
        let request: AVAssetResourceLoadingRequest
        let task: URLSessionDataTask
        let offset: Int64
        let end: Int64?
        let range: String?
        var cursor: Int64 = 0
        var total: Int64?
        init(request: AVAssetResourceLoadingRequest, task: URLSessionDataTask, offset: Int64, end: Int64?, range: String?) {
            self.request = request; self.task = task; self.offset = offset; self.end = end; self.range = range
        }
    }

    init(url: URL, context: MediaRequestContext) { self.originalURL = url; self.context = context; super.init() }

    func asset() -> AVURLAsset {
        var components = URLComponents(url: originalURL, resolvingAgainstBaseURL: false)
        components?.scheme = "e1547-media"
        let asset = AVURLAsset(url: components?.url ?? originalURL)
        asset.resourceLoader.setDelegate(self, queue: queue)
        return asset
    }

    func close() {
        queue.async { [self] in
            guard !closed else { return }; closed = true
            let pending = Array(requests.values); requests.removeAll()
            for loading in pending {
                loading.task.cancel()
                loading.request.finishLoading(with: URLError(.cancelled))
            }
            requests.removeAll(); session?.invalidateAndCancel(); session = nil
        }
    }

    private func transport() -> URLSession {
        if let session { return session }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil; configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil; configuration.urlCache = nil
        let callbacks = OperationQueue(); callbacks.maxConcurrentOperationCount = 1; callbacks.underlyingQueue = queue
        let created = URLSession(configuration: configuration, delegate: self, delegateQueue: callbacks)
        session = created
        return created
    }

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader, shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest) -> Bool {
        guard !closed else { loadingRequest.finishLoading(with: URLError(.cancelled)); return true }
        let data = loadingRequest.dataRequest
        let start = max(data?.currentOffset ?? 0, data?.requestedOffset ?? 0)
        let length = Int64(data?.requestedLength ?? 0)
        let sum = (data?.requestedOffset ?? 0).addingReportingOverflow(length)
        let end = data?.requestsAllDataToEndOfResource == true || sum.overflow ? nil : sum.partialValue
        guard var request = context.apply(to: URLRequest(url: originalURL)) else {
            loadingRequest.finishLoading(with: NativeAPIError.validation); return true
        }
        var range: String?
        if data != nil {
            range = end.map { "bytes=\(start)-\(max(start, $0 - 1))" } ?? "bytes=\(start)-"
            request.setValue(range, forHTTPHeaderField: "Range")
        } else { request.httpMethod = "HEAD" }
        let task = transport().dataTask(with: request)
        requests[task.taskIdentifier] = Loading(request: loadingRequest, task: task, offset: start, end: end, range: range)
        logger.debug("resource_start task=\(task.taskIdentifier) offset=\(start) length=\(length) toEnd=\(data?.requestsAllDataToEndOfResource ?? false)")
        task.resume()
        return true
    }

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader, didCancel loadingRequest: AVAssetResourceLoadingRequest) {
        guard let pair = requests.first(where: { $0.value.request === loadingRequest }) else { return }
        requests.removeValue(forKey: pair.key)?.task.cancel()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        guard let loading = requests[task.taskIdentifier], !closed else { completionHandler(nil); return }
        guard var redirected = context.apply(to: request) else { completionHandler(nil); return }
        redirected.setValue(loading.range, forHTTPHeaderField: "Range")
        completionHandler(redirected)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void) {
        guard let loading = requests[dataTask.taskIdentifier], !closed, let response = response as? HTTPURLResponse else {
            completionHandler(.cancel); return
        }
        guard response.statusCode == 200 || response.statusCode == 206 else {
            finish(dataTask.taskIdentifier, error: NativeAPIError.http(status: response.statusCode))
            completionHandler(.cancel); return
        }
        logger.debug("resource_response task=\(dataTask.taskIdentifier) status=\(response.statusCode) length=\(response.expectedContentLength)")
        let contentRange = Self.parseContentRange(response.value(forHTTPHeaderField: "Content-Range"))
        if response.statusCode == 206, contentRange == nil {
            finish(dataTask.taskIdentifier, error: NativeAPIError.invalidPayload); completionHandler(.cancel); return
        }
        guard (contentRange?.start ?? 0) <= loading.offset else {
            finish(dataTask.taskIdentifier, error: NativeAPIError.invalidPayload); completionHandler(.cancel); return
        }
        loading.cursor = contentRange?.start ?? 0
        loading.total = contentRange?.total ?? (response.expectedContentLength >= 0 ? response.expectedContentLength : nil)
        if let info = loading.request.contentInformationRequest {
            info.contentType = UTType.mpeg4Movie.identifier
            let length = contentRange?.total ?? response.expectedContentLength
            guard length >= 0 else {
                finish(dataTask.taskIdentifier, error: NativeAPIError.invalidPayload); completionHandler(.cancel); return
            }
            info.contentLength = length
            // This loader also serves arbitrary offsets from a 200 response by
            // discarding the prefix incrementally, without buffering the file.
            info.isByteRangeAccessSupported = true
        }
        if loading.request.dataRequest == nil { finish(dataTask.taskIdentifier); completionHandler(.cancel) }
        else { completionHandler(.allow) }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard let loading = requests[dataTask.taskIdentifier], let request = loading.request.dataRequest, !closed else { return }
        let offset = max(loading.offset, request.currentOffset)
        let skip = min(Int64(data.count), max(0, offset - loading.cursor))
        let available = Int64(data.count) - skip
        let length = min(available, loading.end.map { max(0, $0 - max(offset, loading.cursor)) } ?? available)
        if length > 0 { request.respond(with: data.subdata(in: Int(skip)..<Int(skip + length))) }
        loading.cursor += Int64(data.count)
        logger.debug("resource_data task=\(dataTask.taskIdentifier) received=\(data.count) provided=\(length) offset=\(request.currentOffset)")
        if let end = loading.end, request.currentOffset >= end { finish(dataTask.taskIdentifier) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let loading = requests[task.taskIdentifier] else { return }
        if error == nil, let data = loading.request.dataRequest, let total = loading.total,
           data.currentOffset < min(loading.end ?? total, total) {
            finish(task.taskIdentifier, error: NativeAPIError.invalidPayload)
        } else { finish(task.taskIdentifier, error: error) }
    }

    private func finish(_ id: Int, error: Error? = nil) {
        guard let loading = requests.removeValue(forKey: id) else { return }
        logger.debug("resource_finish task=\(id) failed=\(error != nil)")
        if let error { loading.request.finishLoading(with: error) }
        else { loading.request.finishLoading() }
        loading.task.cancel()
    }

    static func parseContentRange(_ value: String?) -> (start: Int64, end: Int64, total: Int64)? {
        guard let value, value.hasPrefix("bytes ") else { return nil }
        let parts = value.dropFirst(6).split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, let total = Int64(parts[1]), total > 0 else { return nil }
        let bounds = parts[0].split(separator: "-", omittingEmptySubsequences: false)
        guard bounds.count == 2, let start = Int64(bounds[0]), let end = Int64(bounds[1]), start >= 0, end >= start, end < total else { return nil }
        return (start, end, total)
    }
}
