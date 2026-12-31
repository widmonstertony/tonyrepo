import SwiftUI
import WebKit

struct SteamWebSignInSheet: View {
    @Environment(\.dismiss) private var dismiss
    let onSignedIn: (_ cookie: String, _ refresh: String?) -> Void

    @State private var statusText = "请登录 Steam 社区账号以同步你的创意工坊订阅与收藏"

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack {
                    Image(systemName: "lock.shield")
                        .foregroundStyle(.green)
                    Text(statusText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.horizontal)
                .padding(.vertical, 8)
                .background(Color(UIColor.secondarySystemBackground))

                SteamLoginWebView { cookie, refresh in
                    onSignedIn(cookie, refresh)
                    dismiss()
                }
            }
            .navigationTitle("Steam 社区登录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }
}

private struct SteamLoginWebView: UIViewRepresentable {
    let onCaptured: (_ cookie: String, _ refresh: String?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onCaptured: onCaptured) }

    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: .zero, configuration: cfg)
        webView.navigationDelegate = context.coordinator
        if let url = URL(string: "https://steamcommunity.com/login/home/?goto=%2Fapp%2F431960%2Fworkshop%2F") {
            webView.load(URLRequest(url: url))
        }
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate {
        let onCaptured: (_ cookie: String, _ refresh: String?) -> Void
        private var captured = false

        init(onCaptured: @escaping (_ cookie: String, _ refresh: String?) -> Void) {
            self.onCaptured = onCaptured
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            checkCookies(in: webView)
        }

        func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
            checkCookies(in: webView)
        }

        private func checkCookies(in webView: WKWebView) {
            guard !captured else { return }
            webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { [weak self] cookies in
                guard let self, !self.captured else { return }
                func belongs(_ cookie: HTTPCookie, to domain: String) -> Bool {
                    cookie.domain == domain || cookie.domain == "." + domain
                }
                let secure = cookies.first {
                    $0.name == "steamLoginSecure" && belongs($0, to: "steamcommunity.com") && !$0.value.isEmpty
                }?.value
                let refresh = cookies.first {
                    $0.name == "steamRefresh_steam" && belongs($0, to: "login.steampowered.com") && !$0.value.isEmpty
                }?.value
                if let secure {
                    self.captured = true
                    DispatchQueue.main.async {
                        self.onCaptured(secure, refresh)
                    }
                }
            }
        }
    }
}
