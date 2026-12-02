import Foundation
import UIKit
import SharedAPI
import Kingfisher
import Observation
import CryptoKit

/// Media credentials and URL cache entries belong to an identity, including
/// identities on the same origin. Downloads and saved originals live elsewhere.
@MainActor @Observable final class MediaCacheService {
    let cache: ImageCache
    let scope: String
    let downloader: ImageDownloader
    let options: KingfisherOptionsInfo
    let requestModifier: AnyModifier
    let redirectHandler: AnyRedirectHandler
    let requestContext: MediaRequestContext
    private(set) var diskBytes: UInt = 0
    private(set) var memoryBytes = 0
    private(set) var isClearing = false
    private(set) var failed = false

    init(identity: Identity, secrets: IdentitySecrets) {
        // Deterministic keys change with credentials, while the identity has one
        // bounded cache directory across refreshes and credential edits.
        let components = [identity.host, identity.username ?? "", secrets.apiKey ?? "", secrets.cookieHeader(host: URL(string: identity.host)?.host ?? "") ?? ""]
            + secrets.headers.sorted { $0.key < $1.key }.flatMap { [$0.key, $0.value] }
        let data = (try? JSONEncoder().encode(components)) ?? Data()
        scope = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        cache = ImageCache(name: "identity." + identity.id.uuidString)
        downloader = ImageDownloader(name: "identity." + identity.id.uuidString)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        downloader.sessionConfiguration = configuration
        requestContext = MediaRequestContext(identity: identity, secrets: secrets)
        let requestContext = requestContext
        requestModifier = AnyModifier { requestContext.apply(to: $0) }
        redirectHandler = AnyRedirectHandler { _, _, request, completion in completion(requestContext.apply(to: request)) }
        options = [.targetCache(cache), .downloader(downloader), .requestModifier(requestModifier), .redirectHandler(redirectHandler)]
        AppImageCache.shared.register(self)
    }

    func image(_ url: URL) -> KFImage {
        KFImage(source: .network(resource(url))).targetCache(cache).downloader(downloader).requestModifier(requestModifier).redirectHandler(redirectHandler)
    }

    func resource(_ url: URL) -> KF.ImageResource {
        KF.ImageResource(downloadURL: url, cacheKey: scope + ":" + url.absoluteString)
    }

    /// A smaller copy of the post already in memory: the detail's sample, or the grid's
    /// downsampled thumbnail. It stands in while a larger file downloads.
    func cachedPreview(for post: Post) -> UIImage? {
        for url in [post.sampleURL, post.previewURL].compactMap({ $0 }) {
            let key = resource(url).cacheKey
            if let image = cache.retrieveImageInMemoryCache(forKey: key)
                ?? cache.retrieveImageInMemoryCache(forKey: key, options: [.processor(DownsamplingImageProcessor(size: CGSize(width: 1024, height: 1024)))]) {
                return image
            }
        }
        return nil
    }

    func measure() async {
        do {
            diskBytes = try await cache.diskStorageSize
            memoryBytes = cache.memoryStorageCacheCost
            failed = false
        } catch { failed = true }
    }
    func clear() async {
        guard !isClearing else { return }
        isClearing = true
        // Clear only Kingfisher-owned data. SwiftData, Keychain and originals are untouched.
        cache.clearMemoryCache()
        await cache.clearDiskCache()
        await measure()
        isClearing = false
    }
    func cancelDownloads() { downloader.cancelAll() }
}

struct MediaRequestContext: Sendable {
    let identity: Identity
    let secrets: IdentitySecrets
    func apply(to original: URLRequest) -> URLRequest? {
        var request = original
        let host = URL(string: identity.host)?.host ?? ""
        let config = ApiSessionConfig(baseUrl: identity.host, userAgent: AccountSession.userAgent,
                                      username: identity.username, apiKey: secrets.apiKey,
                                      cookie: secrets.cookieHeader(host: host), headers: secrets.headers)
        let headers = config.headersForUrl(url: request.url?.absoluteString ?? "")
        guard !headers.isEmpty else { return nil }
        // Redirects can inherit fields, so remove all session-owned fields first.
        for name in secrets.headers.keys { request.setValue(nil, forHTTPHeaderField: name) }
        for name in ["Authorization", "Cookie", "User-Agent"] { request.setValue(nil, forHTTPHeaderField: name) }
        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }
        return request
    }
}
