import Foundation
import Testing
@testable import FolioCore

struct FeedClientTests {
    private let base = URL(string: "https://example.com/news/rss.xml")!

    @Test func readsRSSWithExtensionsAndRelativeLinks() throws {
        let data = Data("""
        <rss version="2.0" xmlns:content="http://purl.org/rss/1.0/modules/content/"
             xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:media="http://search.yahoo.com/mrss/">
          <channel>
            <title>Field Notes</title><link>../</link>
            <item>
              <guid isPermaLink="false">story-1</guid><title>Sun &amp; soil</title>
              <link>../first</link><dc:creator>Ada</dc:creator>
              <pubDate>Wed, 25 Nov 2026 16:00:00 GMT</pubDate>
              <description><![CDATA[<p>Here &amp; there.&nbsp;</p><p>Read on.</p>]]></description>
              <content:encoded><![CDATA[<p>The <em>whole</em> story.</p>]]></content:encoded>
              <media:group><media:thumbnail url="../cover.jpg"/></media:group>
            </item>
          </channel>
        </rss>
        """.utf8)

        let feed = try FeedParser.parse(data, baseURL: base)
        let entry = try #require(feed.entries.first)
        #expect(feed.title == "Field Notes")
        #expect(feed.websiteURL?.absoluteString == "https://example.com/")
        #expect(entry.id == "story-1")
        #expect(entry.title == "Sun & soil")
        #expect(entry.link?.absoluteString == "https://example.com/first")
        #expect(entry.author == "Ada")
        #expect(entry.summary == "Here & there. Read on.")
        #expect(entry.content == "<p>The <em>whole</em> story.</p>")
        #expect(entry.publishedAt == Date(timeIntervalSince1970: 1_795_622_400))
        #expect(entry.imageURL?.absoluteString == "https://example.com/cover.jpg")
    }

    @Test func readsPrefixedAtomAndRetainsXHTMLContent() throws {
        let data = Data("""
        <atom:feed xmlns:atom="http://www.w3.org/2005/Atom" xml:base="https://other.example/journal/">
          <atom:title>Journal</atom:title>
          <atom:link rel="self" href="atom.xml" />
          <atom:link rel="alternate" href="./" />
          <atom:author><atom:name>Editorial Desk</atom:name></atom:author>
          <atom:entry xml:base="entries/">
            <atom:id>urn:example:notes</atom:id><atom:title type="html">A &lt;b&gt;day&lt;/b&gt;</atom:title>
            <atom:link rel="enclosure" type="image/webp" href="day.webp" />
            <atom:link href="day" />
            <atom:updated>2026-11-25T16:00:00.000Z</atom:updated>
            <atom:content type="xhtml"><div xmlns="http://www.w3.org/1999/xhtml"><p>Good <em>day</em> &amp; night.</p></div></atom:content>
          </atom:entry>
        </atom:feed>
        """.utf8)

        let feed = try FeedParser.parse(data, baseURL: base)
        let entry = try #require(feed.entries.first)
        #expect(feed.websiteURL?.absoluteString == "https://other.example/journal/")
        #expect(entry.id == "urn:example:notes")
        #expect(entry.title == "A day")
        #expect(entry.author == "Editorial Desk")
        #expect(entry.link?.absoluteString == "https://other.example/journal/entries/day")
        #expect(entry.imageURL?.absoluteString == "https://other.example/journal/entries/day.webp")
        #expect(entry.publishedAt == Date(timeIntervalSince1970: 1_795_622_400))
        #expect(entry.summary == "Good day & night.")
        #expect(entry.content.contains("<p>Good <em>day</em> &amp; night.</p>"))
    }

    @Test func interpretsTwoDigitMailYearsInLegacyRSSFeeds() throws {
        let data = Data("""
        <rss version="2.0"><channel><title>Archive</title>
          <item><guid>recent</guid><title>Recent</title><pubDate>Thu, 26 Nov 26 20:00 GMT</pubDate></item>
          <item><guid>earlier</guid><title>Earlier</title><pubDate>31 Dec 99 23:59:59 +0000</pubDate></item>
        </channel></rss>
        """.utf8)

        let feed = try FeedParser.parse(data, baseURL: base)
        #expect(feed.entries.map(\.publishedAt) == [
            Date(timeIntervalSince1970: 1_795_723_200), Date(timeIntervalSince1970: 946_684_799),
        ])
    }

    @Test func derivesStableIdentifiersAndFindsInlineImage() throws {
        let data = Data("""
        <rss version="2.0"><channel><title>Notes</title>
          <item><title>Article</title><description><![CDATA[<p>Two &Eacute;tudes</p><img src="cover.png">]]></description></item>
          <item><title>Article</title><description><![CDATA[<p>Three &Eacute;tudes</p>]]></description></item>
        </channel></rss>
        """.utf8)

        let first = try FeedParser.parse(data, baseURL: base)
        let second = try FeedParser.parse(data, baseURL: base)
        #expect(first.entries.count == 2)
        #expect(Set(first.entries.map(\.id)).count == 2)
        #expect(first.entries.map(\.id) == second.entries.map(\.id))
        #expect(first.entries.first?.summary == "Two Études")
        #expect(first.entries.first?.imageURL?.absoluteString == "https://example.com/news/cover.png")
    }

    @Test func distinguishesEmptyFeedsFromUnrelatedOrBrokenDocuments() throws {
        let empty = Data("<rss version=\"2.0\"><channel><title>Empty</title></channel></rss>".utf8)
        let unrelated = Data("<html><head><title>Page</title></head><body></body></html>".utf8)
        let broken = Data("<rss><channel><title>Broken</title>".utf8)
        #expect(try FeedParser.parse(empty, baseURL: base).entries.isEmpty)
        #expect(throws: FeedError.invalidFeed) { try FeedParser.parse(unrelated, baseURL: base) }
        #expect(throws: FeedError.invalidFeed) { try FeedParser.parse(broken, baseURL: base) }
    }

    @Test func discoversFeedFromRedirectedWebsiteAndTriesAlternates() async throws {
        let start = URL(string: "https://example.com/")!
        let redirected = URL(string: "https://magazine.example/edition/today/")!
        let unavailable = URL(string: "https://magazine.example/edition/missing")!
        let discovered = URL(string: "https://magazine.example/edition/index.atom?a=1&b=2")!
        let canonical = URL(string: "https://feed.example/canonical.xml")!
        let transport = TestTransport(replies: [
            start: .init(url: redirected, type: "text/html", text: """
            <!doctype html><html><head><base href="../">
            <LINK TYPE="application/rss+xml" href="missing" REL="ALTERNATE">
            <link href='index.atom?a=1&amp;b=2' rel='alternate' type='application/atom+xml'>
            </head><body></body></html>
            """),
            unavailable: .init(url: unavailable, status: 404, text: "Missing"),
            discovered: .init(url: canonical, type: "application/atom+xml", text: """
            <feed xmlns="http://www.w3.org/2005/Atom"><title>Magazine</title><link href="about"/></feed>
            """)
        ])

        let fetched = try await FeedClient(transport: transport.fetch).fetch(start)
        #expect(fetched.url == canonical)
        #expect(fetched.document.title == "Magazine")
        #expect(fetched.document.websiteURL?.absoluteString == "https://feed.example/about")
        #expect(await transport.requests == [start, unavailable, discovered])
    }

    @Test func distinguishesInvalidURLHTTPStatusAndMissingFeed() async throws {
        let unavailable = URL(string: "https://example.com/unavailable")!
        let website = URL(string: "https://example.com/website")!
        let transport = TestTransport(replies: [
            unavailable: .init(url: unavailable, status: 503, text: "Unavailable"),
            website: .init(url: website, type: "text/html", text: "<html><head></head><body>Blog</body></html>")
        ])
        let client = FeedClient(transport: transport.fetch)

        await #expect(throws: FeedError.invalidURL) { try await client.fetch(URL(fileURLWithPath: "/tmp/feed.xml")) }
        await #expect(throws: FeedError.httpStatus(503)) { try await client.fetch(unavailable) }
        await #expect(throws: FeedError.feedNotFound) { try await client.fetch(website) }
        #expect(await transport.requests == [unavailable, website])
    }

    @Test func propagatesCancellationAndExplainsTimeout() async {
        let cancelled = FeedClient(transport: { _ in throw URLError(.cancelled) })
        let timedOut = FeedClient(transport: { _ in throw URLError(.timedOut) })
        await #expect(throws: CancellationError.self) { try await cancelled.fetch(base) }
        await #expect(throws: FeedError.timedOut) { try await timedOut.fetch(base) }
    }
}

private actor TestTransport {
    struct Reply: Sendable {
        let url: URL
        var status = 200
        var type = "text/plain"
        let text: String
    }

    let replies: [URL: Reply]
    private(set) var requests: [URL] = []

    init(replies: [URL: Reply]) {
        self.replies = replies
    }

    func fetch(_ request: URLRequest) async throws -> (Data, URLResponse) {
        let url = try #require(request.url)
        requests.append(url)
        let reply = try #require(replies[url])
        let response = try #require(HTTPURLResponse(
            url: reply.url, statusCode: reply.status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": reply.type]
        ))
        return (Data(reply.text.utf8), response)
    }
}
