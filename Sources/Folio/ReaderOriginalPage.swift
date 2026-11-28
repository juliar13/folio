import AppKit
import SwiftUI
import WebKit

struct ReaderOriginalPage: View {
    let url: URL
    let palette: FolioPalette
    let onBack: () -> Void

    @State private var loadState = OriginalPageLoadState.loading

    var body: some View {
        VStack(spacing: 0) {
            Button(action: onBack) {
                Label("フィード本文に戻る", systemImage: "chevron.left")
                    .font(.system(size: 12, weight: .semibold))
                    .padding(.vertical, 11)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(palette.accent)
            .accessibilityIdentifier("article.original.back")
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 28)

            Rectangle().fill(palette.line).frame(height: 1)
                .accessibilityHidden(true)

            OriginalPageWebView(url: url, loadState: $loadState)
                .accessibilityIdentifier("article.original.page")
                .accessibilityHidden(loadState != .visible)
                .opacity(loadState == .visible ? 1 : 0)
                .overlay {
                    switch loadState {
                    case .loading:
                        ProgressView("元の記事を読み込み中")
                            .controlSize(.small)
                            .foregroundStyle(palette.muted)
                    case .failed:
                        VStack(spacing: 10) {
                            Text("元の記事を読み込めませんでした")
                                .foregroundStyle(palette.ink)
                            Link("ブラウザで開く", destination: url)
                                .foregroundStyle(palette.accent)
                        }
                        .font(.system(size: 13))
                        .padding()
                    case .visible:
                        EmptyView()
                    }
                }
        }
        .background(palette.paper)
    }
}

private enum OriginalPageLoadState {
    case loading, visible, failed
}

private struct OriginalPageWebView: NSViewRepresentable {
    let url: URL
    @Binding var loadState: OriginalPageLoadState

    func makeCoordinator() -> Coordinator {
        Coordinator(loadState: $loadState)
    }

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.mediaTypesRequiringUserActionForPlayback = .all

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        webView.load(URLRequest(url: url))
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {}

    static func dismantleNSView(_ webView: WKWebView, coordinator: Coordinator) {
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        webView.stopLoading()
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        let loadState: Binding<OriginalPageLoadState>

        init(loadState: Binding<OriginalPageLoadState>) {
            self.loadState = loadState
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            if action.targetFrame?.isMainFrame == false { return .allow }
            return isWebLink(action.request.url) ? .allow : .cancel
        }

        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                     for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if action.navigationType == .linkActivated, isWebLink(action.request.url) {
                webView.load(action.request)
            }
            return nil
        }

        func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
            loadState.wrappedValue = .visible
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
            showFailure(error)
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
            showFailure(error)
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            loadState.wrappedValue = .failed
        }

        private func showFailure(_ error: any Error) {
            guard (error as? URLError)?.code != .cancelled else { return }
            loadState.wrappedValue = .failed
        }

        private func isWebLink(_ url: URL?) -> Bool {
            guard let scheme = url?.scheme?.lowercased(), url?.host != nil else { return false }
            return scheme == "https" || scheme == "http"
        }
    }
}
