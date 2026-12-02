import WebKit
import XCTest

@MainActor
final class WebKitProbeTests: XCTestCase {
    func testChallengeWebViewRetainsHttpOnlyCookieAndPropagatesUserAgent() async throws {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 320, height: 480), configuration: configuration)
        webView.customUserAgent = "e1547-native-p0-webkit"
        let observer = NavigationObserver()
        webView.navigationDelegate = observer
        let cookie = try XCTUnwrap(HTTPCookie(properties: [
            .domain: "127.0.0.1", .path: "/", .name: "p0_challenge", .value: "synthetic",
            HTTPCookiePropertyKey("HttpOnly"): "TRUE"
        ]))
        let store = configuration.websiteDataStore.httpCookieStore
        await store.setCookie(cookie)
        let cookies = await store.allCookies()
        let stored = try XCTUnwrap(cookies.first { $0.name == "p0_challenge" })
        XCTAssertTrue(stored.isHTTPOnly)
        XCTAssertEqual(stored.value, "synthetic")
        let url = try XCTUnwrap(URL(string: "http://127.0.0.1:18087/probe.html"))
        webView.load(URLRequest(url: url))
        for _ in 0..<200 where !observer.finished && observer.error == nil {
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertNil(observer.error)
        XCTAssertTrue(observer.finished, "Loopback WebKit navigation must complete")
        let browserAgent = try await string("navigator.userAgent", in: webView)
        let receivedAgent = try await string("window.probeHeaders.userAgent", in: webView)
        let receivedCookies = try await string("window.probeHeaders.cookie", in: webView)
        let scriptCookies = try await string("document.cookie", in: webView)
        XCTAssertEqual(browserAgent, "e1547-native-p0-webkit")
        XCTAssertEqual(receivedAgent, "e1547-native-p0-webkit")
        XCTAssertTrue(receivedCookies.contains("p0_challenge=synthetic"))
        XCTAssertFalse(scriptCookies.contains("p0_challenge"))
        await store.deleteCookie(stored)
        let remaining = await store.allCookies()
        XCTAssertFalse(remaining.contains { $0.name == "p0_challenge" })
        webView.stopLoading()
        webView.navigationDelegate = nil
    }

    private func string(_ script: String, in webView: WKWebView) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            webView.evaluateJavaScript(script) { result, error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume(returning: result as? String ?? "") }
            }
        }
    }
}

@MainActor
private final class NavigationObserver: NSObject, WKNavigationDelegate {
    var finished = false
    var error: Error?
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finished = true }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { self.error = error }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { self.error = error }
}
