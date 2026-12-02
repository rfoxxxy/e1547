import SwiftUI
import WebKit

@MainActor @Observable final class ChallengeBrowser {
    let webView: WKWebView
    let identity: Identity
    let generation: UUID
    let cookieHeader: String?
    private var isActive = true
    init(identity: Identity, generation: UUID, userAgent: String = AccountSession.userAgent, cookieHeader: String? = nil) {
        self.identity = identity; self.generation = generation; self.cookieHeader = cookieHeader
        let config = WKWebViewConfiguration()
        // Never share a persistent WK cookie jar between identities, including two
        // identities on the same host. Only approved CF cookies leave this view.
        config.websiteDataStore = .nonPersistent()
        webView = WKWebView(frame: .zero, configuration: config)
        webView.customUserAgent = userAgent
    }
    func load() async {
        guard let url = URL(string: identity.host), let host = url.host else { return }
        for (name, value) in cookiePairs(cookieHeader ?? "") {
            if let cookie = HTTPCookie(properties: [.name: name, .value: value, .domain: host, .path: "/", .secure: url.scheme == "https" ? "TRUE" : "FALSE"]) {
                await webView.configuration.websiteDataStore.httpCookieStore.setCookie(cookie)
            }
        }
        guard isActive else { return }
        webView.load(URLRequest(url: url))
    }
    func cookies() async -> [CloudflareCookie] {
        let host = URL(string: identity.host)?.host ?? ""
        let cookies = await webView.configuration.websiteDataStore.httpCookieStore.allCookies()
        return cookies.compactMap { cookie in
            let copied = CloudflareCookie(name: cookie.name, value: cookie.value, domain: cookie.domain,
                                          path: cookie.path, expires: cookie.expiresDate, secure: cookie.isSecure)
            return CloudflareCookie.isCloudflare(cookie.name) && copied.matches(host: host) ? copied : nil
        }
    }
    func clear() async {
        isActive = false
        webView.stopLoading()
        let store = webView.configuration.websiteDataStore
        await store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
    }
}

struct ChallengeView: View {
    @Environment(\.dismiss) private var dismiss
    let session: AccountSession
    @State private var browser: ChallengeBrowser
    @State private var error = false
    @State private var saving = false
    init(identity: Identity, session: AccountSession) {
        self.session = session
        _browser = State(initialValue: ChallengeBrowser(identity: identity, generation: session.generation, userAgent: session.effectiveUserAgent, cookieHeader: session.cookieHeader))
    }
    var body: some View {
        NavigationStack {
            ChallengeWebView(browser: browser)
                .navigationTitle("challenge.title")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("action.cancel") { dismiss() } }
                }
                .flowFooter {
                        FlowActionButton(title: "action.continue") {
                            saving = true
                            Task {
                                do {
                                    let cookies = await browser.cookies()
                                    guard !cookies.isEmpty else { error = true; saving = false; return }
                                    try session.acceptCookies(cookies, identityID: browser.identity.id, generation: browser.generation)
                                    dismiss()
                                } catch { self.error = true; saving = false }
                            }
                        }.disabled(saving)
                }
                .alert("challenge.incomplete", isPresented: $error) { Button("action.ok", role: .cancel) {} }
        }
        .onDisappear { Task { await browser.clear() } }
    }
}

private struct ChallengeWebView: UIViewRepresentable {
    let browser: ChallengeBrowser
    func makeCoordinator() -> Coordinator { Coordinator(host: URL(string: browser.identity.host)?.host ?? "") }
    func makeUIView(context: Context) -> WKWebView {
        browser.webView.navigationDelegate = context.coordinator
        Task { await browser.load() }
        return browser.webView
    }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        uiView.stopLoading(); uiView.navigationDelegate = nil
    }
    final class Coordinator: NSObject, WKNavigationDelegate {
        let host: String
        init(host: String) { self.host = host }
        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
            guard let url = navigationAction.request.url else { decisionHandler(.cancel); return }
            // Challenge scripts/subframes may use Cloudflare; main-frame navigation
            // cannot carry the user into an unrelated login inside this resolver.
            if navigationAction.targetFrame?.isMainFrame != false && url.host != host {
                decisionHandler(.cancel); return
            }
            decisionHandler(["https", "http", "about"].contains(url.scheme ?? "") ? .allow : .cancel)
        }
    }
}
