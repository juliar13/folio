import FolioCore
import SwiftUI
import WebKit

struct ReaderXPost: View {
    let post: XPost
    let fallback: String
    let palette: FolioPalette

    @State private var height: CGFloat?

    var body: some View {
        if height == 0 {
            VStack(alignment: .leading, spacing: 8) {
                if !fallback.isEmpty {
                    Text(fallback)
                        .font(.system(size: 14))
                        .foregroundStyle(palette.ink)
                        .lineSpacing(7)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Link(destination: post.url) {
                    Label("X で見る", systemImage: "arrow.up.right")
                        .font(.system(size: 12, weight: .semibold))
                }
                .foregroundStyle(palette.accent)
            }
        } else {
            XPostWebView(post: post, palette: palette, height: $height)
                .frame(maxWidth: 550)
                .frame(height: height ?? 38)
                .opacity(height == nil ? 0 : 1)
                .overlay(alignment: .leading) {
                    if height == nil {
                        ProgressView("X の投稿を読み込み中")
                            .controlSize(.small)
                            .font(.system(size: 12))
                            .foregroundStyle(palette.muted)
                    }
                }
                .accessibilityIdentifier("article.xPost")
        }
    }
}

private struct XPostWebView: NSViewRepresentable {
    let post: XPost
    let palette: FolioPalette
    @Binding var height: CGFloat?
    @Environment(\.openURL) private var openURL

    func makeCoordinator() -> Coordinator {
        Coordinator(height: $height, openURL: openURL)
    }

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.mediaTypesRequiringUserActionForPlayback = .all
        configuration.userContentController.add(context.coordinator, name: "embedHeight")

        let webView = InlineArticleWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.underPageBackgroundColor = NSColor(palette.paper)
        webView.loadHTMLString(html, baseURL: nil)
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        context.coordinator.openURL = openURL
    }

    static func dismantleNSView(_ webView: WKWebView, coordinator: Coordinator) {
        webView.stopLoading()
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "embedHeight")
        webView.navigationDelegate = nil
    }

    private var html: String {
        let theme = palette.isDark ? "dark" : "light"
        return """
        <!doctype html>
        <html lang="ja">
        <head>
          <meta charset="utf-8">
          <meta name="viewport" content="width=device-width, initial-scale=1">
          <meta http-equiv="Content-Security-Policy" content="default-src 'none';
            script-src 'nonce-folio-x-post' https://platform.x.com https://platform.twitter.com;
            style-src 'unsafe-inline';
            frame-src https://platform.x.com https://platform.twitter.com https://syndication.twitter.com;
            connect-src https://syndication.twitter.com https://cdn.syndication.twimg.com">
          <style>
            html, body { margin: 0; overflow: hidden; }
            #post { display: flow-root; }
          </style>
        </head>
        <body>
          <div id="post"></div>
          <script nonce="folio-x-post">
            const container = document.getElementById('post');
            const report = (height) => window.webkit.messageHandlers.embedHeight.postMessage(height);
            const timeout = setTimeout(() => report(0), 12000);
            const script = document.createElement('script');
            script.src = 'https://platform.x.com/widgets.js';
            script.onerror = () => report(0);
            script.onload = async () => {
              try {
                const embed = await twttr.widgets.createTweet('\(post.id)', container, {
                  theme: '\(theme)', lang: 'ja', dnt: true, conversation: 'none'
                });
                if (!embed) { report(0); return; }
                const resize = new ResizeObserver(() => {
                  const height = Math.ceil(container.getBoundingClientRect().height);
                  if (height > 1) { clearTimeout(timeout); report(height); }
                });
                resize.observe(container);
              } catch { report(0); }
            };
            document.head.append(script);
          </script>
        </body>
        </html>
        """
    }

    @MainActor
    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        let height: Binding<CGFloat?>
        var openURL: OpenURLAction

        init(height: Binding<CGFloat?>, openURL: OpenURLAction) {
            self.height = height
            self.openURL = openURL
        }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.frameInfo.isMainFrame, let size = message.body as? Double, (0...10_000).contains(size) else { return }
            height.wrappedValue = size
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard let url = action.request.url else { return .cancel }
            if action.navigationType == .linkActivated {
                if ["https", "http"].contains(url.scheme?.lowercased() ?? "") { openURL(url) }
                return .cancel
            }
            if url.absoluteString == "about:blank" { return .allow }
            guard action.targetFrame?.isMainFrame == false, url.scheme == "https",
                  ["platform.x.com", "platform.twitter.com", "syndication.twitter.com"].contains(url.host) else {
                return .cancel
            }
            return .allow
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
            height.wrappedValue = 0
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            height.wrappedValue = 0
        }
    }
}
