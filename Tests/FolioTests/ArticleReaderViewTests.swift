import AppKit
import SwiftUI
import Testing
import WebKit
@testable import Folio
@testable import FolioCore

@MainActor
@Suite(.serialized, .timeLimit(.minutes(1)))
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
        defer { window.orderOut(nil) }
        let hosting = try #require(window.contentView)
        let player = try #require(webView(in: hosting))

        #expect(player is InlineArticleWebView)
        #expect(!player.configuration.websiteDataStore.isPersistent)
        #expect(player.configuration.mediaTypesRequiringUserActionForPlayback == .all)
    }

    @Test func rendersFeedPhotosAndFormattingInTheArticlePane() async throws {
        let source = Subscription(title: "配信元", url: nil)
        let photo = try #require(URL(string: "https://example.com/photo.jpg"))
        let article = Article(subscriptionID: source.id, entry: FeedEntry(
            id: "rich", title: "写真の記事", link: URL(string: "https://example.com/article/1"),
            summary: "記事の冒頭 […]", content: """
            <p><img src="/photo.jpg" alt="本文の写真"></p>
            <p><strong>記事の冒頭</strong>、<a href="/related">関連情報</a></p>
            <img src="javascript:void(0)" alt="無効な画像">
            <script>document.body.innerHTML = '非表示';</script>
            """, imageURL: photo
        ))
        let window = readerWindow(article, source: source, store: nil)
        defer { window.orderOut(nil) }
        let hosting = try #require(window.contentView)
        let reader = try #require(webView(in: hosting))
        var images: [String]?
        for _ in 0..<100 {
            images = try await reader.evaluateJavaScript("Array.from(document.images, image => image.src)") as? [String]
            if images?.isEmpty == false { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(images == [photo.absoluteString])
        let lead = try await reader.evaluateJavaScript("document.querySelector('strong')?.textContent") as? String
        let link = try await reader.evaluateJavaScript("document.querySelector('a')?.href") as? String
        let order = try await reader.evaluateJavaScript(
            "document.querySelector('img').compareDocumentPosition(document.querySelector('strong'))"
        ) as? Int
        #expect(lead == "記事の冒頭")
        #expect(link == "https://example.com/related")
        #expect(order == 4)
        #expect(!reader.configuration.websiteDataStore.isPersistent)
    }

    @Test func scrollsTheArticleFromTheHTMLBodyMarginsAndToolbar() async throws {
        let source = Subscription(title: "配信元", url: nil)
        let url = try #require(URL(string: "http://127.0.0.1:1/article"))
        let article = Article(subscriptionID: source.id, entry: FeedEntry(
            id: "long-html", title: "写真の記事", link: url,
            content: #"<img src="/photo.jpg" alt="本文の写真">"# +
                String(repeating: "<p><strong>長い記事の本文</strong></p>", count: 60)
        ))
        var openedURL: URL?
        let window = readerWindow(article, source: source, store: nil, openURL: OpenURLAction {
            openedURL = $0
            return .handled
        })
        window.makeKeyAndOrderFront(nil)
        defer { window.orderOut(nil) }
        let hosting = try #require(window.contentView)
        let body = try #require(webView(in: hosting))
        let scroll = try #require(body.enclosingScrollView)
        for _ in 0..<100 {
            if body.bounds.height > hosting.bounds.height { break }
            try await Task.sleep(for: .milliseconds(20))
            hosting.layoutSubtreeIfNeeded()
        }
        try #require(body.bounds.height > hosting.bounds.height)

        // Reserve the photo's area without depending on a remote image download.
        _ = try await body.evaluateJavaScript("document.images[0].style.cssText = 'width: 100%; height: 240px'")
        window.displayIfNeeded()

        let center = NSPoint(x: 320, y: 300)
        let margin = NSPoint(x: 12, y: 300)
        let toolbar = NSPoint(x: 320, y: hosting.bounds.height - 28)
        let steps: [(NSPoint, Int32)] = [(center, -10), (margin, -10), (toolbar, -10), (center, 10)]
        for (point, delta) in steps {
            let before = scroll.contentView.bounds.minY
            let target = try #require(hosting.hitTest(point))
            if point == center {
                try #require(target === body || target.isDescendant(of: body))
            }
            try wheel(delta, over: target)
            for _ in 0..<50 {
                if scroll.contentView.bounds.minY != before { break }
                try await Task.sleep(for: .milliseconds(10))
            }
            let after = scroll.contentView.bounds.minY
            #expect(delta < 0 ? after > before : after < before, "Wheel at \(point)")
        }

        // The pinned toolbar should still receive clicks above the scrolled HTML.
        hosting.layoutSubtreeIfNeeded()
        try click(x: scroll.contentView.frame.maxX - 43, fromTop: 28, in: window)
        try await Task.sleep(for: .milliseconds(50))
        #expect(openedURL == url)
    }

    @Test func opensTheArticleURLWhenClickingTheTitle() async throws {
        let source = Subscription(title: "配信元", url: nil)
        let url = try #require(URL(string: "https://example.com/articles/library-news"))
        let article = Article(subscriptionID: source.id, entry: .init(
            id: "title-link", title: "図書館のお知らせ", link: url, content: "フィード本文"
        ))
        var openedURLs: [URL] = []
        let window = readerWindow(article, source: source, store: nil, openURL: OpenURLAction {
            openedURLs.append($0)
            return .handled
        })
        window.makeKeyAndOrderFront(nil)
        defer { window.orderOut(nil) }

        try click(x: 90, fromTop: 148, in: window)
        try await Task.sleep(for: .milliseconds(50))
        #expect(openedURLs == [url])
    }

    @Test func ignoresTitleClicksWhenArticleHasNoWebURL() async throws {
        let source = Subscription(title: "配信元", url: nil)
        let article = Article(subscriptionID: source.id, entry: .init(
            id: "title-no-link", title: "図書館のお知らせ", link: URL(string: "javascript:alert(1)"), content: "フィード本文"
        ))
        var openedURLs: [URL] = []
        let window = readerWindow(article, source: source, store: nil, openURL: OpenURLAction {
            openedURLs.append($0)
            return .handled
        })
        window.makeKeyAndOrderFront(nil)
        defer { window.orderOut(nil) }

        try click(x: 90, fromTop: 148, in: window)
        try await Task.sleep(for: .milliseconds(50))
        #expect(openedURLs.isEmpty)
    }

    @Test func providesContextMenuForArticleTitleWithLink() async throws {
        let source = Subscription(title: "配信元", url: nil)
        let url = try #require(URL(string: "http://127.0.0.1:1/article"))
        let article = Article(subscriptionID: source.id, entry: .init(
            id: "title-context-menu", title: "図書館のお知らせ", link: url, content: "フィード本文"
        ))
        var openedURLs: [URL] = []
        var copiedTexts: [String] = []
        let window = readerWindow(article, source: source, store: nil, openURL: OpenURLAction {
            openedURLs.append($0)
            return .handled
        }, copyText: {
            copiedTexts.append($0)
        })
        let hosting = try #require(window.contentView)
        window.makeKeyAndOrderFront(nil)
        defer { window.orderOut(nil) }

        let menu = try contextMenu(at: 90, fromTop: 148, in: window)
        let titles = menu.items.filter { !$0.isSeparatorItem }.map(\.title)
        #expect(titles == ["ブラウザで開く", "Folio内で読む", "タイトルをコピー", "リンクをコピー"])

        try performMenuItem(titled: "ブラウザで開く", in: menu)
        try performMenuItem(titled: "タイトルをコピー", in: menu)
        try performMenuItem(titled: "リンクをコピー", in: menu)
        try performMenuItem(titled: "Folio内で読む", in: menu)
        try await Task.sleep(for: .milliseconds(50))
        hosting.layoutSubtreeIfNeeded()

        #expect(openedURLs == [url])
        #expect(copiedTexts == ["図書館のお知らせ", url.absoluteString])
        #expect(webView(in: hosting) != nil)
    }

    @Test func providesTitleCopyContextMenuWhenArticleHasNoWebURL() async throws {
        let source = Subscription(title: "配信元", url: nil)
        let article = Article(subscriptionID: source.id, entry: .init(
            id: "title-context-menu-no-link", title: "図書館のお知らせ", link: URL(string: "javascript:alert(1)"), content: "フィード本文"
        ))
        var copiedTexts: [String] = []
        let window = readerWindow(article, source: source, store: nil, copyText: {
            copiedTexts.append($0)
        })
        window.makeKeyAndOrderFront(nil)
        defer { window.orderOut(nil) }

        let menu = try contextMenu(at: 90, fromTop: 148, in: window)
        let titles = menu.items.filter { !$0.isSeparatorItem }.map(\.title)
        #expect(titles == ["タイトルをコピー"])

        try performMenuItem(titled: "タイトルをコピー", in: menu)
        try await Task.sleep(for: .milliseconds(50))
        #expect(copiedTexts == ["図書館のお知らせ"])
    }

    @Test func opensTheOriginalInTheBrowserOrInTheArticlePane() async throws {
        let source = Subscription(title: "配信元", url: nil)
        let url = try #require(URL(string: "http://127.0.0.1:1/article"))
        let article = Article(subscriptionID: source.id, entry: .init(
            id: "original", title: "図書館のお知らせ", link: url, content: "フィード本文"
        ))
        var openedURLs: [URL] = []
        let window = readerWindow(article, source: source, store: nil, openURL: OpenURLAction {
            openedURLs.append($0)
            return .handled
        })
        let hosting = try #require(window.contentView)
        #expect(webView(in: hosting) == nil)

        window.makeKeyAndOrderFront(nil)
        defer { window.orderOut(nil) }
        // These points are inside the two footer buttons in the short, 640 × 600 reader fixture.
        try click(x: 90, fromTop: 244, in: window)
        try await Task.sleep(for: .milliseconds(50))
        #expect(openedURLs == [url])
        #expect(webView(in: hosting) == nil)

        try click(x: 220, fromTop: 244, in: window)
        try await Task.sleep(for: .milliseconds(50))
        hosting.layoutSubtreeIfNeeded()
        let page = try #require(webView(in: hosting))
        #expect(!page.configuration.websiteDataStore.isPersistent)
        #expect(openedURLs == [url])

        try click(x: 90, fromTop: 75, in: window)
        try await Task.sleep(for: .milliseconds(50))
        hosting.layoutSubtreeIfNeeded()
        #expect(webView(in: hosting) == nil)
    }

    private func render(_ article: Article, source: Subscription, store: ArticleSummaryStore) throws -> Data {
        let window = readerWindow(article, source: source, store: store)
        defer { window.orderOut(nil) }
        let hosting = try #require(window.contentView)
        let image = try #require(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
        hosting.cacheDisplay(in: hosting.bounds, to: image)
        return try #require(image.tiffRepresentation)
    }

    private func readerWindow(_ article: Article, source: Subscription, store: ArticleSummaryStore?,
                              openURL: OpenURLAction = OpenURLAction { _ in .discarded },
                              copyText: @escaping @MainActor (String) -> Void = { _ in }) -> NSWindow {
        let view = ArticleReaderView(article: article, subscription: source, summaries: store,
                                     onToggleRead: {}, onToggleSaved: {}, copyText: copyText)
            .frame(width: 640, height: 600)
            .environment(\.colorScheme, .light)
            .environment(\.openURL, openURL)
        _ = NSApplication.shared
        let bounds = NSRect(x: 0, y: 0, width: 640, height: 600)
        let window = NSWindow(contentRect: bounds, styleMask: .borderless, backing: .buffered, defer: false)
        let hosting = NSHostingView(rootView: view)
        window.contentView = hosting
        hosting.layoutSubtreeIfNeeded()
        return window
    }

    private func contextMenu(at x: CGFloat, fromTop: CGFloat, in window: NSWindow) throws -> NSMenu {
        let content = try #require(window.contentView)
        let y = content.isFlipped ? fromTop : content.bounds.height - fromTop
        let location = content.convert(NSPoint(x: x, y: y), to: nil)
        let event = try #require(NSEvent.mouseEvent(
            with: .rightMouseDown, location: location, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        ))
        var responder: NSResponder? = content.hitTest(location)
        while let current = responder {
            if let view = current as? NSView, let menu = view.menu(for: event) {
                return menu
            }
            responder = current.nextResponder
        }
        Issue.record("No context menu found at (\(x), \(fromTop)).")
        throw CancellationError()
    }

    private func performMenuItem(titled title: String, in menu: NSMenu) throws {
        let index = try #require(menu.items.firstIndex { $0.title == title })
        menu.performActionForItem(at: index)
    }

    private func webView(in view: NSView) -> WKWebView? {
        (view as? WKWebView) ?? view.subviews.lazy.compactMap { webView(in: $0) }.first
    }

    private func wheel(_ delta: Int32, over target: NSView) throws {
        let wheel = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .line,
                                        wheelCount: 1, wheel1: delta, wheel2: 0, wheel3: 0))
        let event = try #require(NSEvent(cgEvent: wheel))
        target.scrollWheel(with: event)
    }

    private func click(x: CGFloat, fromTop: CGFloat, in window: NSWindow) throws {
        let content = try #require(window.contentView)
        let y = content.isFlipped ? fromTop : content.bounds.height - fromTop
        let location = content.convert(NSPoint(x: x, y: y), to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try #require(NSEvent.mouseEvent(with: type, location: location, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            window.sendEvent(event)
        }
    }
}
