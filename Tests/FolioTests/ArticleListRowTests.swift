import AppKit
import SwiftUI
import Testing
@testable import Folio
@testable import FolioCore

@MainActor
@Suite(.serialized, .timeLimit(.minutes(1)))
struct ArticleListRowTests {
    @Test func displaysTheSubscriptionsFaviconInTheArticleRow() async throws {
        let website = try #require(URL(string: "https://blog.example/journal/"))
        let feed = try #require(URL(string: "https://feeds.example/rss.xml"))
        let icon = website.appendingPathComponent("icon.svg")
        let client = FaviconClient { request in
            let url = try #require(request.url)
            let body: String
            let contentType: String
            switch url {
            case website:
                body = "<link rel='icon' href='icon.svg'>"
                contentType = "text/html"
            case icon:
                body = """
                    <svg xmlns="http://www.w3.org/2000/svg" width="48" height="48">
                        <rect width="48" height="48" fill="#ff00ff"/>
                    </svg>
                    """
                contentType = "image/svg+xml"
            default:
                throw URLError(.resourceUnavailable)
            }
            let response = try #require(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil,
                                                       headerFields: ["Content-Type": contentType]))
            return (Data(body.utf8), response)
        }
        let source = Subscription(title: "Example", url: feed, websiteURL: website)
        let article = Article(subscriptionID: source.id, entry: .init(id: "1", title: "An article"))
        let row = ArticleListRow(article: article, source: source, selected: false, faviconClient: client) {}
            .frame(width: 320, height: 100)
            .environment(\.colorScheme, .light)
        _ = NSApplication.shared
        let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 320, height: 100), styleMask: .borderless,
                              backing: .buffered, defer: false)
        let hosting = NSHostingView(rootView: row)
        window.contentView = hosting
        window.orderFront(nil)
        defer { window.orderOut(nil) }

        for _ in 0..<40 {
            hosting.layoutSubtreeIfNeeded()
            let bitmap = try #require(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
            hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
            let scale = CGFloat(bitmap.pixelsWide) / hosting.bounds.width
            let x = Int(20 * scale)
            let displaysFavicon = (0..<bitmap.pixelsHigh).contains { y in
                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return false }
                return min(color.redComponent, color.blueComponent) - color.greenComponent > 0.3
            }
            if displaysFavicon { return }
            try await Task.sleep(for: .milliseconds(25))
        }
        Issue.record("The article row did not display the favicon from its subscription website.")
    }

    @Test(arguments: [ColorScheme.light, .dark])
    func readStateChangesTheRowBackgroundEvenWhileSelected(scheme: ColorScheme) throws {
        let source = Subscription(title: "Example", url: nil)
        let unread = Article(subscriptionID: source.id, entry: FeedEntry(id: "1", title: "An article"))
        var read = unread
        read.isRead = true

        let unreadBackground = try rowBackground(unread, source: source, selected: false, scheme: scheme)
        let readBackground = try rowBackground(read, source: source, selected: false, scheme: scheme)
        let selectedUnread = try rowBackground(unread, source: source, selected: true, scheme: scheme)
        let selectedRead = try rowBackground(read, source: source, selected: true, scheme: scheme)

        #expect(readBackground != unreadBackground)
        #expect(selectedRead != selectedUnread)
        #expect(selectedRead != readBackground)
    }

    private func rowBackground(_ article: Article, source: Subscription, selected: Bool, scheme: ColorScheme) throws -> NSColor {
        let row = ArticleListRow(article: article, source: source, selected: selected) {}
            .frame(width: 320)
            .background(FolioPalette(scheme).list)
            .environment(\.colorScheme, scheme)
        let renderer = ImageRenderer(content: row)
        let bitmap = NSBitmapImageRep(cgImage: try #require(renderer.cgImage))
        // Sample the row between the selection indicator and the content leading edge.
        return try #require(bitmap.colorAt(x: 7, y: bitmap.pixelsHigh / 2))
    }
}
