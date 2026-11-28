import Foundation
import Testing
@testable import FolioCore

@MainActor
struct OPMLImportTests {
    @Test func exportsGroupedAndUncategorizedFeedsAndRoundTrips() throws {
        let grouped = Subscription(title: "森 & <海> \"便り\"", url: URL(string: "https://example.org/rss?a=1&b=2"),
                                   websiteURL: URL(string: "https://example.org/"), category: "暮らし & 文化")
        let other = Subscription(title: "技術", url: URL(string: "https://example.com/atom"))
        let sample = Subscription(title: "Sample", url: nil)
        let article = Article(subscriptionID: grouped.id, entry: .init(id: "1", title: "Local article"), isSaved: true)
        let original = ReaderLibrary(initial: .init(subscriptions: [grouped, other, sample], articles: [article]),
                                     client: FeedClient())

        let data = original.exportOPML()
        let xml = try XMLDocument(data: data)
        let root = try #require(xml.rootElement())
        #expect(root.name == "opml")
        #expect(root.attribute(forName: "version")?.stringValue == "2.0")

        let restored = ReaderLibrary(client: FeedClient())
        let result = try restored.importOPML(data)
        #expect(result.added == 2)
        #expect(result.skipped == 0)
        #expect(restored.snapshot.articles.isEmpty)
        let feeds = Dictionary(uniqueKeysWithValues: restored.snapshot.subscriptions.map { ($0.title, $0) })
        #expect(feeds[grouped.title]?.category == grouped.category)
        #expect(feeds[grouped.title]?.url == grouped.url)
        #expect(feeds[grouped.title]?.websiteURL == grouped.websiteURL)
        #expect(feeds[other.title]?.category == "")
    }

    @Test func exportsAnImportableEmptyLibrary() throws {
        let library = ReaderLibrary(client: FeedClient())
        let result = try library.importOPML(library.exportOPML())
        #expect(result.added == 0)
        #expect(result.skipped == 0)
    }

    @Test func roundTripsAnEmptyFolderAndKeepsARepeatedImportIdempotent() throws {
        let original = ReaderLibrary(client: FeedClient())
        try original.createFolder("あとで & 資料")

        let restored = ReaderLibrary(client: FeedClient())
        let data = original.exportOPML()
        for _ in 0..<2 {
            let result = try restored.importOPML(data)
            #expect(result.added == 0 && result.skipped == 0)
            #expect(restored.categories == ["あとで & 資料"])
            #expect(restored.snapshot.subscriptions.isEmpty)
        }
    }

    @Test func preservesCategoriesSkipsDuplicatesAndPersists() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("Library.json")
        let existing = Subscription(title: "Existing", url: URL(string: "https://example.org/"))
        let saved = Article(subscriptionID: existing.id, entry: .init(id: "a", title: "Saved"), isSaved: true)
        let library = ReaderLibrary(fileURL: file, initial: .init(subscriptions: [existing], articles: [saved]), client: FeedClient())
        let data = Data("""
        <opml version="2.0"><body>
          <outline text="blog">
            <outline title="A &amp; B" xmlUrl="https://example.com/rss" htmlUrl="https://example.com"/>
            <outline text="Duplicate" xmlUrl="https://EXAMPLE.ORG:443/#section"/>
            <outline text="Invalid" xmlUrl="file:///tmp/rss"/>
          </outline>
          <outline text="Parent"><outline text="Empty"/></outline>
          <outline text="Link" type="link" url="https://example.org/"/>
        </body></opml>
        """.utf8)

        let result = try library.importOPML(data)
        #expect(result.added == 1)
        #expect(result.skipped == 2)
        let repeatImport = try library.importOPML(data)
        #expect(repeatImport.added == 0)
        let stored = ReaderLibrary(fileURL: file, client: FeedClient()).snapshot
        #expect(stored.articles == [saved])
        #expect(stored.folders == ["blog", "Empty"])
        #expect(stored.subscriptions.map(\.title) == ["Existing", "A & B"])
        #expect(stored.subscriptions.last?.category == "blog")
        #expect(stored.subscriptions.last?.websiteURL?.host == "example.com")
    }

    @Test func rejectsNonOPMLAndMalformedFiles() {
        let library = ReaderLibrary(client: FeedClient())
        for xml in ["<html><body/></html>", "<opml><body><outline xmlUrl='https://example.org'/>"] {
            #expect(throws: LibraryError.self) { try library.importOPML(Data(xml.utf8)) }
        }
        #expect(library.snapshot.subscriptions.isEmpty)
    }
}
