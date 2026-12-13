import SwiftUI
import UIKit
import WebKit

/// A payment provider's checkout page, shown in the app so it can tell when the payment ends.
///
/// After paying, the provider sends the page back to Mysterium's payment service. That page is not
/// meant for a browser, and Safari offered it as a file to share, so here it closes the checkout.
struct CheckoutView: View {
    var url: URL
    /// Called when the provider sends the page back to the payment service, paid or cancelled.
    var onReturn: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var page = CheckoutPage()

    var body: some View {
        NavigationStack {
            CheckoutWebView(url: url, page: page, onReturn: onReturn)
                .ignoresSafeArea(edges: .bottom)
                .overlay(alignment: .top) {
                    if page.loading {
                        ProgressView(value: page.progress)
                            .progressViewStyle(.linear)
                            .tint(Color.textPrimary)
                    }
                }
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Close") { dismiss() }
                    }
                    // The site's address, so it is clear who is asking for the card.
                    ToolbarItem(placement: .principal) {
                        if !page.host.isEmpty {
                            Label(page.host, systemImage: "lock.fill")
                                .labelStyle(.titleAndIcon)
                                .font(.subheadline.weight(.medium))
                                .lineLimit(1)
                        }
                    }
                }
        }
    }
}

@Observable
private final class CheckoutPage {
    var host = ""
    var loading = true
    var progress = 0.0
}

private struct CheckoutWebView: UIViewRepresentable {
    var url: URL
    var page: CheckoutPage
    var onReturn: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(page: page, onReturn: onReturn)
    }

    func makeUIView(context: Context) -> WKWebView {
        let webView = WKWebView(frame: .zero, configuration: WKWebViewConfiguration())
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        context.coordinator.observe(webView)
        page.host = url.host() ?? ""
        webView.load(URLRequest(url: url))
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {}

    static func dismantleUIView(_ webView: WKWebView, coordinator: Coordinator) {
        webView.stopLoading()
        coordinator.observations.removeAll()
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        private let page: CheckoutPage
        private let onReturn: () -> Void
        private let log = AppLog.app
        var observations: [NSKeyValueObservation] = []
        /// Set once the page has left the payment service for the provider.
        private var leftService = false
        private var returned = false

        init(page: CheckoutPage, onReturn: @escaping () -> Void) {
            self.page = page
            self.onReturn = onReturn
        }

        func observe(_ webView: WKWebView) {
            observations = [
                webView.observe(\.estimatedProgress) { [weak self] webView, _ in
                    MainActor.assumeIsolated { self?.page.progress = webView.estimatedProgress }
                },
                webView.observe(\.isLoading) { [weak self] webView, _ in
                    MainActor.assumeIsolated { self?.page.loading = webView.isLoading }
                },
                webView.observe(\.url) { [weak self] webView, _ in
                    MainActor.assumeIsolated {
                        if let host = webView.url?.host() { self?.page.host = host }
                    }
                },
            ]
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor action: WKNavigationAction,
            decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
        ) {
            guard let url = action.request.url else { return decisionHandler(.cancel) }

            // Bank apps, PayPal and wallets open by their own links.
            if !["http", "https", "about", "blob", "data"].contains(url.scheme?.lowercased() ?? "") {
                UIApplication.shared.open(url)
                return decisionHandler(.cancel)
            }

            let isService = Self.isPaymentService(url)
            if action.targetFrame?.isMainFrame != false, !isService {
                leftService = true
            }
            if isService, leftService, action.targetFrame?.isMainFrame != false {
                finish(url, reason: "returned to the payment service")
                return decisionHandler(.cancel)
            }
            decisionHandler(.allow)
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor response: WKNavigationResponse,
            decisionHandler: @escaping @MainActor (WKNavigationResponsePolicy) -> Void
        ) {
            // A response the page cannot show would otherwise be dropped silently.
            if response.isForMainFrame, !response.canShowMIMEType, let url = response.response.url {
                finish(url, reason: "sent \(response.response.mimeType ?? "a file")")
                return decisionHandler(.cancel)
            }
            decisionHandler(.allow)
        }

        /// Pop-ups, such as PayPal's sign-in, open in the same view.
        func webView(
            _ webView: WKWebView,
            createWebViewWith configuration: WKWebViewConfiguration,
            for action: WKNavigationAction,
            windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            if action.targetFrame == nil {
                webView.load(action.request)
            }
            return nil
        }

        private func finish(_ url: URL, reason: String) {
            guard !returned else { return }
            returned = true
            // Only the host and path: the query can hold payment details.
            log.info("Checkout \(reason): \(url.host() ?? "")\(url.path())", category: "topup")
            onReturn()
        }

        private static func isPaymentService(_ url: URL) -> Bool {
            guard let host = url.host()?.lowercased() else { return false }
            return host == "mysterium.network" || host.hasSuffix(".mysterium.network")
        }
    }
}
