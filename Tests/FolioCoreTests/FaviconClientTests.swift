import Foundation
import Testing
@testable import FolioCore

struct FaviconClientTests {
    private let feedURL = URL(string: "https://feeds.example/rss.xml?format=rss")!
    private let siteURL = URL(string: "https://blog.example/journal/")!

    @Test func usesTheSubscriptionWebsiteOrTheFeedOrigin() {
        let subscription = Subscription(title: "Journal", url: feedURL, websiteURL: siteURL)
        #expect(FaviconClient.page(for: subscription) == siteURL)
        #expect(FaviconClient.page(for: Subscription(title: "Feed", url: feedURL))
            == URL(string: "https://feeds.example/")!)
        #expect(FaviconClient.page(for: Subscription(title: "Sample", url: nil)) == nil)
    }

    @Test func loadsTheDeclaredIconRelativeToTheRedirectedPagesBase() async throws {
        let redirected = URL(string: "https://www.blog.example/issues/today/")!
        let icon = URL(string: "https://www.blog.example/issues/assets/mark.svg?v=1&theme=auto")!
        let transport = FaviconTestTransport(replies: [
            siteURL: .init(url: redirected, body: Data("""
            <html><head><base href="../assets/">
              <!-- <link rel="icon" href="ignored.png"> -->
              <link href="touch.png" rel="apple-touch-icon">
              <LINK REL="shortcut ICON" HREF="mark.svg?v=1&amp;theme=auto" TYPE="image/svg+xml">
            </head><body></body></html>
            """.utf8)),
            icon: .init(type: "image/svg+xml", body: Data("""
            <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 128 128">
              <rect width="128" height="128" fill="red"/>
            </svg>
            """.utf8)),
        ])

        let image = try #require(await FaviconClient(transport: transport.fetch).icon(for: siteURL))
        #expect(image.width == 48)
        #expect(await transport.requests == [siteURL, icon])
    }

    @Test func fallsBackToTheRedirectedSitesRootIconAfterAnInvalidImage() async throws {
        let redirected = URL(string: "https://www.blog.example/journal/")!
        let invalidIcon = URL(string: "https://www.blog.example/journal/broken.png")!
        let rootIcon = URL(string: "https://www.blog.example/favicon.ico")!
        let transport = FaviconTestTransport(replies: [
            siteURL: .init(url: redirected, body: Data("<link rel='icon' href='broken.png'>".utf8)),
            invalidIcon: .init(type: "image/png", body: Data("<h1>Not an image</h1>".utf8)),
            rootIcon: .init(type: "image/x-icon", body: Self.ico),
        ])

        let image = try #require(await FaviconClient(transport: transport.fetch).icon(for: siteURL))
        #expect(image.width == 16)
        #expect(await transport.requests == [siteURL, invalidIcon, rootIcon])
    }

    @Test func sharesConcurrentLoadsAndReusesTheLoadedIcon() async {
        let icon = URL(string: "https://blog.example/favicon.ico")!
        let transport = FaviconTestTransport(replies: [
            siteURL: .init(status: 404),
            icon: .init(type: "image/png", body: Self.png),
        ])
        let client = FaviconClient(transport: transport.fetch)

        async let first = client.icon(for: siteURL)
        async let second = client.icon(for: siteURL)
        let images = await (first, second)
        #expect(images.0 != nil)
        #expect(images.1 != nil)
        #expect(await client.icon(for: siteURL) != nil)
        #expect(await transport.requests == [siteURL, icon])
    }

    @Test func returnsNoIconWhenTheSiteHasNone() async {
        let icon = URL(string: "https://blog.example/favicon.ico")!
        let transport = FaviconTestTransport(replies: [
            siteURL: .init(body: Data("<link rel='icon' href='file:///tmp/local.png'>".utf8)),
            icon: .init(status: 404),
        ])

        #expect(await FaviconClient(transport: transport.fetch).icon(for: siteURL) == nil)
        #expect(await transport.requests == [siteURL, icon])
    }

    private static let png = Data(base64Encoded:
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4z8AAAAMBAQDJ/pLvAAAAAElFTkSuQmCC"
    )!

    private static let ico = Data([
        0, 0, 1, 0, 1, 0,                    // ICO header with one image.
        16, 16, 0, 0, 1, 0, 32, 0,           // Directory entry dimensions and format.
        104, 4, 0, 0, 22, 0, 0, 0,           // Bitmap length (1128) and offset (22).
        40, 0, 0, 0, 16, 0, 0, 0, 32, 0, 0, 0, 1, 0, 32, 0,
    ]) + Data(repeating: 0, count: 24)        // Remaining bitmap header fields.
        + Data(Array(repeating: [0, 0, 255, 255], count: 16 * 16).joined())
        + Data(repeating: 0, count: 4 * 16)   // Transparency mask.
}

private actor FaviconTestTransport {
    struct Reply {
        var url: URL?
        var status = 200
        var type = "text/html"
        var body = Data()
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
            url: reply.url ?? url, statusCode: reply.status, httpVersion: nil, headerFields: ["Content-Type": reply.type]
        ))
        return (reply.body, response)
    }
}
