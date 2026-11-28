import AppKit
import SwiftUI
import Testing
import WebKit
@testable import Folio
@testable import FolioCore

@MainActor
struct ArticleReaderViewTests {
    @Test func displaysArticleTitlesBeyondTwoLines() throws {
        let source = Subscription(title: "配信元", url: nil)
        let store = ArticleSummaryStore { _ in [] }
        let firstTwoLines = "図書館からのお知らせ\n冬の読書会を開催します"
        let article = Article(subscriptionID: source.id, entry: FeedEntry(
            id: "long-title", title: firstTwoLines + "\n参加申し込みは月曜日から", content: "本文"
        ))
        var alternate = article
        alternate.entry.title = firstTwoLines + "\n会場は市立図書館の2階"

        let original = try render(article, source: source, store: store)
        let alternateTitle = try render(alternate, source: source, store: store)
        #expect(original != alternateTitle)
    }

    @Test func rendersArticleBodyBeforeSummaryAndAddsTheSummaryWhenItIsReady() async throws {
        let source = Subscription(title: "配信元", url: nil)
        let title = "図書館のお知らせ"
        let body = "市立図書館は12月に読書会を開きます。定員は20人です。"
        let entry = FeedEntry(id: "1", title: title, content: body)
        let article = Article(subscriptionID: source.id, entry: entry)
        var withoutBody = article
        withoutBody.entry.content = ""
        let store = ArticleSummaryStore { _ in ["読書会を12月に開催。定員は20人。"] }
        let library = ReaderLibrary(initial: .init(subscriptions: [source], articles: [article]),
                                    client: FeedClient(), articleSummaries: store)

        let pending = try render(article, source: source, store: store)
        let emptyBody = try render(withoutBody, source: source, store: store)
        #expect(pending != emptyBody)

        library.startArticleSummaries()
        await store.worker?.value
        #expect(store.points(for: article.id) == ["読書会を12月に開催。定員は20人。"])
        let ready = try render(article, source: source, store: store)
        #expect(ready != pending)
    }

    @Test func placesAnInlinePlayerInTheArticleReader() throws {
        let source = Subscription(title: "配信元", url: nil)
        let article = Article(subscriptionID: source.id, entry: FeedEntry(
            id: "x-video", title: "動画の記事", content: """
            <p>ここから本文</p>
            <blockquote class="twitter-video"><a href="https://x.com/creator/status/123">動画</a></blockquote>
            <p>本文の続き</p>
            """
        ))
        let window = readerWindow(article, source: source, store: nil)
        let hosting = try #require(window.contentView)
        let player = try #require(webView(in: hosting))

        #expect(!player.configuration.websiteDataStore.isPersistent)
        #expect(player.configuration.mediaTypesRequiringUserActionForPlayback == .all)
    }

    private func render(_ article: Article, source: Subscription, store: ArticleSummaryStore) throws -> Data {
        let window = readerWindow(article, source: source, store: store)
        let hosting = try #require(window.contentView)
        let image = try #require(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
        hosting.cacheDisplay(in: hosting.bounds, to: image)
        return try #require(image.tiffRepresentation)
    }

    private func readerWindow(_ article: Article, source: Subscription, store: ArticleSummaryStore?) -> NSWindow {
        let view = ArticleReaderView(article: article, subscription: source, summaries: store,
                                     onToggleRead: {}, onToggleSaved: {})
            .frame(width: 640, height: 600)
            .environment(\.colorScheme, .light)
        _ = NSApplication.shared
        let bounds = NSRect(x: 0, y: 0, width: 640, height: 600)
        let window = NSWindow(contentRect: bounds, styleMask: .borderless, backing: .buffered, defer: false)
        let hosting = NSHostingView(rootView: view)
        window.contentView = hosting
        hosting.layoutSubtreeIfNeeded()
        return window
    }

    private func webView(in view: NSView) -> WKWebView? {
        (view as? WKWebView) ?? view.subviews.lazy.compactMap { webView(in: $0) }.first
    }
}
