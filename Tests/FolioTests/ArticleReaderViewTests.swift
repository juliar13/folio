import AppKit
import SwiftUI
import Testing
@testable import Folio
@testable import FolioCore

@MainActor
struct ArticleReaderViewTests {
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

    private func render(_ article: Article, source: Subscription, store: ArticleSummaryStore) throws -> Data {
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
        let image = try #require(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
        hosting.cacheDisplay(in: hosting.bounds, to: image)
        return try #require(image.tiffRepresentation)
    }
}
