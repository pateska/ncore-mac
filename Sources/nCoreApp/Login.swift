import SwiftUI
import WebKit

/// A belépés az nCore saját oldalán történik, az app csak a munkamenet sütijeit használja.
@MainActor
enum LoginSession {
    nonisolated static func isNCore(_ domain: String) -> Bool {
        let d = domain.hasPrefix(".") ? String(domain.dropFirst()) : domain
        return d == "ncore.pro" || d.hasSuffix(".ncore.pro")
    }

    static func copyCookies() async {
        for c in await WKWebsiteDataStore.default().httpCookieStore.allCookies() where isNCore(c.domain) {
            HTTPCookieStorage.shared.setCookie(c)
        }
    }

    static func clear() async {
        let store = WKWebsiteDataStore.default().httpCookieStore
        for c in await store.allCookies() where isNCore(c.domain) { await store.deleteCookie(c) }
        for c in HTTPCookieStorage.shared.cookies ?? [] where isNCore(c.domain) { HTTPCookieStorage.shared.deleteCookie(c) }
    }
}

struct LoginView: View {
    let onLogin: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Bejelentkezés az nCore oldalán").font(.headline)
                Spacer()
                Button("Mégse") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding()
            LoginWebView(onLogin: onLogin)
        }
        .frame(width: 900, height: 640)
    }
}

private struct LoginWebView: NSViewRepresentable {
    let onLogin: () -> Void
    func makeCoordinator() -> Coordinator { Coordinator(onLogin: onLogin) }

    func makeNSView(context: Context) -> WKWebView {
        let view = WKWebView()
        view.navigationDelegate = context.coordinator
        view.load(URLRequest(url: URL(string: "https://ncore.pro/login.php")!))
        return view
    }

    func updateNSView(_ view: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate {
        let onLogin: () -> Void
        private var done = false
        init(onLogin: @escaping () -> Void) { self.onLogin = onLogin }

        /// Titkosítatlan oldal a belépőablakban sem nyílhat meg.
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            action.request.url?.scheme == "http" ? .cancel : .allow
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard !done, let url = webView.url, url.host == "ncore.pro",
                  url.path == "/index.php" || url.path == "/" else { return }
            done = true
            Task { @MainActor in
                await LoginSession.copyCookies()
                onLogin()
            }
        }
    }
}
