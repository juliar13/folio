import AppKit
import FolioCore
import SwiftUI
import Testing
@testable import Folio

@MainActor
struct ArticleListRowTests {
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
