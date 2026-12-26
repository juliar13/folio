import WebKit

/// Inline content expands to its full height, so only the article should scroll.
final class InlineArticleWebView: WKWebView {
    override func scrollWheel(with event: NSEvent) {
        guard let scrollView = enclosingScrollView else {
            super.scrollWheel(with: event)
            return
        }
        scrollView.scrollWheel(with: event)
    }
}
