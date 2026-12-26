import AppKit
import FolioCore
import SwiftUI
import WebKit

struct ReaderHTMLBody: View {
    let html: ArticleBodyHTML
    let palette: FolioPalette
    @State private var height: CGFloat?

    var body: some View {
        if height == 0 {
            Text(html.fallback)
                .font(.system(size: 14))
                .foregroundStyle(palette.ink)
                .lineSpacing(7)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            ArticleHTMLWebView(markup: html.markup, palette: palette, height: $height)
                .frame(maxWidth: .infinity)
                .frame(height: height ?? 30)
        }
    }
}

private struct ArticleHTMLWebView: NSViewRepresentable {
    let markup: String
    let palette: FolioPalette
    @Binding var height: CGFloat?
    @Environment(\.openURL) private var openURL

    func makeCoordinator() -> Coordinator {
        Coordinator(height: $height, openURL: openURL)
    }

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        let controller = configuration.userContentController
        controller.add(context.coordinator, contentWorld: .defaultClient, name: "articleHeight")
        controller.addUserScript(WKUserScript(source: """
        const content = document.getElementById('folio-article');
        const observer = new ResizeObserver(() => {
          window.webkit.messageHandlers.articleHeight.postMessage(content.getBoundingClientRect().height);
        });
        observer.observe(content);
        """, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient))

        let view = InlineArticleWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = context.coordinator
        view.underPageBackgroundColor = NSColor(palette.paper)
        return view
    }

    func updateNSView(_ view: WKWebView, context: Context) {
        let coordinator = context.coordinator
        coordinator.openURL = openURL
        let page = document
        if coordinator.loadedDocument != page {
            coordinator.loadedDocument = page
            view.underPageBackgroundColor = NSColor(palette.paper)
            view.loadHTMLString(page, baseURL: nil)
        }
    }

    static func dismantleNSView(_ view: WKWebView, coordinator: Coordinator) {
        view.navigationDelegate = nil
        view.stopLoading()
        view.configuration.userContentController.removeScriptMessageHandler(forName: "articleHeight", contentWorld: .defaultClient)
    }

    private var document: String {
        """
        <!doctype html>
        <html lang="ja">
        <head>
        <meta charset="utf-8">
        <meta name="referrer" content="no-referrer">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src https: http:; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'">
        <style>
          html, body { margin: 0; overflow: hidden; background: \(cssColor(palette.paper)); }
          body { color: \(cssColor(palette.ink)); font: 14px/1.75 -apple-system, sans-serif; overflow-wrap: anywhere; }
          #folio-article { display: flow-root; }
          #folio-article > :first-child { margin-top: 0; }
          #folio-article > :last-child { margin-bottom: 0; }
          p, figure { margin: 0 0 14px; }
          figure, blockquote { max-width: 100%; }
          img { display: block; max-width: 100%; height: auto; margin-inline: auto; }
          figcaption { color: \(cssColor(palette.muted)); font-size: .9em; text-align: center; }
          a { color: \(cssColor(palette.accent)); }
          blockquote { margin-inline: 0; padding-inline-start: 12px; border-inline-start: 2px solid \(cssColor(palette.line)); }
          pre { white-space: pre-wrap; }
          table { border-collapse: collapse; max-width: 100%; }
          th, td { border: 1px solid \(cssColor(palette.line)); padding: 2px 6px; }
        </style>
        </head>
        <body><main id="folio-article">\(markup)</main></body>
        </html>
        """
    }

    private func cssColor(_ color: Color) -> String {
        let rgb = NSColor(color).usingColorSpace(.sRGB) ?? .black
        return "rgb(\(Int((rgb.redComponent * 255).rounded())), \(Int((rgb.greenComponent * 255).rounded())), \(Int((rgb.blueComponent * 255).rounded())))"
    }

    @MainActor
    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        let height: Binding<CGFloat?>
        var openURL: OpenURLAction
        var loadedDocument: String?

        init(height: Binding<CGFloat?>, openURL: OpenURLAction) {
            self.height = height
            self.openURL = openURL
        }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.frameInfo.isMainFrame, let value = message.body as? Double, value.isFinite else { return }
            let next = max(1, ceil(value))
            if height.wrappedValue != next { height.wrappedValue = next }
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard let url = action.request.url else { return .cancel }
            if action.navigationType == .linkActivated {
                if let scheme = url.scheme, ["https", "http"].contains(scheme), url.host != nil { openURL(url) }
                return .cancel
            }
            return url.absoluteString == "about:blank" ? .allow : .cancel
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
            if (error as? URLError)?.code != .cancelled { height.wrappedValue = 0 }
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            height.wrappedValue = 0
        }
    }
}
