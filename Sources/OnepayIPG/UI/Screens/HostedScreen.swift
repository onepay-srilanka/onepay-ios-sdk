import OnepayCore
import SwiftUI
import WebKit

/// The bank's 3-D Secure page or the provider's card page inside the sheet.
/// Onepay keeps only the slim banner above and the cancel footer below; the
/// provider's page owns the middle, edge to edge.
struct HostedScreen: View {
    @Environment(\.onepayTheme) private var t
    @ObservedObject var c: PaymentController
    @State private var loaded = false
    @State private var host = ""

    /// Shortest step that still shows the banner and the footer around the page.
    private static let roomForChrome: CGFloat = 220

    var body: some View {
        if let challenge = c.challenge {
            GeometryReader { geo in
                // When the keyboard leaves too little room the banner and footer
                // collapse in place, so the web view keeps its position and
                // does not reload.
                let chrome = geo.size.height >= OnepayFont.scaled(Self.roomForChrome)
                VStack(spacing: 0) {
                    if chrome { banner }
                    ZStack {
                        HostedWebView(
                            challenge: challenge,
                            onReturn: { url in Task { await c.onHostedReturn(url) } },
                            onLoaded: { loaded = true },
                            onError: { c.hostedPageFailed() },
                            onHost: { if !$0.isEmpty, $0 != host { host = $0 } }
                        )
                        if !loaded {
                            t.mist.overlay(loading, alignment: .top)
                        }
                    }
                    // Flutter's bordered Container pads the page by its 1 pt lines.
                    .padding(.vertical, 1)
                    .background(t.mist)
                    .overlay(VStack(spacing: 0) {
                        Rectangle().fill(t.line).frame(height: 1)
                        Spacer(minLength: 0)
                        Rectangle().fill(t.line).frame(height: 1)
                    })
                    if chrome { footer }
                }
            }
            .screenIn()
            .onAppear { host = challenge.displayHost ?? challenge.url?.host ?? "" }
        }
    }

    private var banner: some View {
        HStack(spacing: 8) {
            GlyphView(.lock, color: t.green)
            // Stacked, so that neither a long bank host nor large text cuts
            // the other off.
            VStack(alignment: .leading, spacing: 0) {
                Text("You're on a secure payment page").onepay(13, color: t.ink2)
                if !host.isEmpty { Text(host).onepay(12, color: t.ink3, height: 1.4) }
            }
            .fullWidth()
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .accessibilityElement(children: .combine)
    }

    private var footer: some View {
        HStack(spacing: 0) {
            Text("Don't close this sheet until you're back here.").onepay(12, color: t.ink3, height: 1.4)
                .fullWidth()
            TextAction(label: "Cancel") { c.cancelHosted() }
        }
        .padding(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 8))
    }

    private var loading: some View {
        VStack(alignment: .leading, spacing: 0) {
            ShimmerBox(height: 26, widthFactor: 0.48)
            Spacer().frame(height: 14)
            ShimmerBox(height: 14, widthFactor: 0.86)
            Spacer().frame(height: 14)
            ShimmerBox(height: 14, widthFactor: 0.72)
            Spacer().frame(height: 24)
            ShimmerBox(height: 48, radius: 10)
            Spacer().frame(height: 14)
            ShimmerBox(height: 48, radius: 10)
        }
        .padding(EdgeInsets(top: 28, leading: 24, bottom: 0, trailing: 24))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Loading the secure page")
    }
}

/// A `WKWebView` that never stores cookies or data, loads only https pages,
/// and reports the navigation to the return URL instead of following it.
struct HostedWebView: UIViewRepresentable {
    let challenge: HostedChallenge
    let onReturn: (URL) -> Void
    let onLoaded: () -> Void
    let onError: () -> Void
    let onHost: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        // Nothing the bank's page sets outlives the payment.
        config.websiteDataStore = .nonPersistent()
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        let web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = context.coordinator
        web.uiDelegate = context.coordinator
        web.isOpaque = false
        web.backgroundColor = .clear
        web.scrollView.backgroundColor = .clear
        web.allowsLinkPreview = false
        if let url = challenge.url {
            web.load(URLRequest(url: url))
        } else if let html = challenge.html {
            web.loadHTMLString(html, baseURL: nil)
        }
        return web
    }

    func updateUIView(_ web: WKWebView, context: Context) { context.coordinator.parent = self }

    static func dismantleUIView(_ web: WKWebView, coordinator: Coordinator) {
        web.stopLoading()
        web.navigationDelegate = nil
        web.uiDelegate = nil
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        var parent: HostedWebView
        private var returned = false
        private static let allowedSchemes: Set<String> = ["https", "about", "data"]

        init(_ parent: HostedWebView) { self.parent = parent }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
            guard let url = action.request.url else { return decisionHandler(.cancel) }
            if url.absoluteString.hasPrefix(parent.challenge.returnURL.absoluteString) {
                decisionHandler(.cancel)
                if !returned {
                    returned = true
                    parent.onReturn(url)
                }
                return
            }
            decisionHandler(Self.allowedSchemes.contains(url.scheme?.lowercased() ?? "") ? .allow : .cancel)
        }

        func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
            parent.onHost(webView.url?.host ?? "")
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { parent.onLoaded() }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            fail(error)
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { fail(error) }

        private func fail(_ error: Error) {
            let e = error as NSError
            // Our own cancel of the return URL, or a policy change, is not a failure.
            if returned || (e.domain == NSURLErrorDomain && e.code == NSURLErrorCancelled)
                || (e.domain == "WebKitErrorDomain" && e.code == 102) { return }
            parent.onError()
        }

        /// `target="_blank"` links open in the same view.
        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                     for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if action.targetFrame == nil { webView.load(action.request) }
            return nil
        }
    }
}
