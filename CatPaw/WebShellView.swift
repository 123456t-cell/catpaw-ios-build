import SwiftUI
import WebKit

// MARK: - WebView 容器

final class WebContainer: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate {
    let webView: WKWebView

    /// nil 表示加载成功
    var onState: ((String?) -> Void)?

    private var lastURL: URL?

    override init() {
        let cfg = WKWebViewConfiguration()
        cfg.allowsInlineMediaPlayback = true
        cfg.mediaTypesRequiringUserActionForPlayback = []
        cfg.allowsAirPlayForMediaPlayback = true
        cfg.preferences.javaScriptCanOpenWindowsAutomatically = true
        cfg.defaultWebpagePreferences.allowsContentJavaScript = true

        webView = WKWebView(frame: .zero, configuration: cfg)
        super.init()

        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        webView.isOpaque = false
        webView.backgroundColor = .black
        webView.scrollView.backgroundColor = .black
        webView.scrollView.contentInsetAdjustmentBehavior = .automatic
        webView.customUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"
    }

    func load(_ url: URL, force: Bool = false) {
        guard force || lastURL != url else { return }
        lastURL = url
        var req = URLRequest(url: url)
        req.timeoutInterval = 20
        req.cachePolicy = .reloadIgnoringLocalCacheData
        webView.load(req)
    }

    func reload() { webView.reload() }

    private func report(_ error: Error) {
        let ns = error as NSError
        // 用户主动中断（例如切换页面）不算错误
        if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled { return }
        let text: String
        switch ns.code {
        case NSURLErrorCannotConnectToHost, NSURLErrorCannotFindHost, NSURLErrorTimedOut, NSURLErrorNetworkConnectionLost:
            text = "连不上服务：\(lastURL?.host ?? "")。请确认电脑端的服务已经启动，手机和电脑在同一个 Wi-Fi，地址和端口填写正确。"
        default:
            text = "页面加载失败（\(ns.code)）。"
        }
        onState?(text)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        onState?(nil)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        report(error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        report(error)
    }

    // 处理 target=_blank / window.open：就地打开
    func webView(_ webView: WKWebView,
                 createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = navigationAction.request.url {
            webView.load(URLRequest(url: url))
        }
        return nil
    }
}

// MARK: - 承载视图

struct WebViewHost: UIViewRepresentable {
    let webView: WKWebView

    func makeUIView(context: Context) -> WKWebView { webView }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

// MARK: - 外壳

struct WebShellView: View {
    let url: URL
    let reloadToken: UUID

    @EnvironmentObject private var model: ShellModel
    @StateObject private var container = WebContainer()
    @State private var errorText: String?
    @State private var controlsVisible = true

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            WebViewHost(webView: container.webView)
                .ignoresSafeArea()

            if let errorText {
                errorPanel(errorText)
            }

            VStack {
                Spacer()
                if controlsVisible {
                    controls
                        .padding(.bottom, 6)
                        .transition(.opacity)
                }
            }
        }
        .onAppear {
            container.onState = { message in
                DispatchQueue.main.async {
                    withAnimation(.easeInOut(duration: 0.2)) { errorText = message }
                }
            }
            container.load(url, force: true)
        }
        .onChange(of: reloadToken) { _ in
            errorText = nil
            container.load(url, force: true)
        }
    }

    private var controls: some View {
        HStack(spacing: 18) {
            button("chevron.left") {
                if container.webView.canGoBack { container.webView.goBack() }
            }
            button("arrow.clockwise") {
                errorText = nil
                container.reload()
            }
            button("gearshape") {
                model.showSettings = true
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.08)))
        .padding(.bottom, 4)
    }

    private func button(_ name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name)
                .font(.system(size: 17, weight: .semibold))
                .frame(width: 38, height: 30)
                .foregroundStyle(.white)
        }
    }

    private func errorPanel(_ text: String) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "wifi.exclamationmark")
                .font(.system(size: 34))
                .foregroundStyle(.white.opacity(0.7))

            Text(text)
                .font(.footnote)
                .multilineTextAlignment(.center)
                .foregroundStyle(.white.opacity(0.75))
                .fixedSize(horizontal: false, vertical: true)

            Text(model.endpoint)
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(.white.opacity(0.4))
                .lineLimit(1)
                .truncationMode(.middle)

            HStack(spacing: 12) {
                Button("重试") {
                    errorText = nil
                    container.load(url, force: true)
                }
                .buttonStyle(.borderedProminent)
                .tint(.white)

                Button("改地址") { model.showSettings = true }
                    .buttonStyle(.bordered)
                    .tint(.white)
            }
        }
        .padding(26)
        .frame(maxWidth: 330)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(.white.opacity(0.1)))
        .padding(24)
    }
}
