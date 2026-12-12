import Foundation
import Testing
@testable import FolioCore

struct ArticlePreviewClientTests {
    @Test func usesPublisherCoverRelativeToTheRedirectedArticle() async throws {
        let article = try #require(URL(string: "https://example.org/old"))
        let finalURL = try #require(URL(string: "https://news.example.org/articles/feature.html"))
        let client = ArticlePreviewClient { request in
            #expect(request.url == article)
            let html = """
            <html><head>
              <!-- <meta property="og:image" content="/comment.jpg"> -->
              <script>const mock = '<body><meta property="og:image" content="/script.jpg">';</script>
              <meta name="twitter:image" content="/secondary.jpg">
              <meta content="../photos/feature.jpg?width=650&amp;quality=90" property="OG:IMAGE">
            </head><body><img src="/advertisement.jpg"></body></html>
            """
            let response = try #require(HTTPURLResponse(url: finalURL, statusCode: 200, httpVersion: nil,
                                                       headerFields: ["Content-Type": "text/html; charset=utf-8"]))
            return (Data(html.utf8), response)
        }

        let cover = await client.imageURL(for: article)
        #expect(cover?.absoluteString == "https://news.example.org/photos/feature.jpg?width=650&quality=90")
    }

    @Test func fallsBackToTwitterMetadataAndIgnoresNonWebImages() async throws {
        let page = try #require(URL(string: "https://example.org/article"))
        let client = ArticlePreviewClient { _ in
            let html = """
            <head><meta property="og:image" content="file:///tmp/photo.jpg">
            <meta name="twitter:image:src" content="//photos.example.org/feature.jpg"></head>
            """
            let response = try #require(HTTPURLResponse(url: page, statusCode: 200, httpVersion: nil,
                                                       headerFields: ["Content-Type": "text/html"]))
            return (Data(html.utf8), response)
        }
        #expect(await client.imageURL(for: page)?.absoluteString == "https://photos.example.org/feature.jpg")
    }

    @Test func leavesTheExcerptUsableWhenTheWebsiteFailsOrHasNoCover() async throws {
        let page = try #require(URL(string: "https://example.org/article"))
        let missingCover = ArticlePreviewClient { _ in
            let response = try #require(HTTPURLResponse(url: page, statusCode: 200, httpVersion: nil,
                                                       headerFields: ["Content-Type": "text/html"]))
            return (Data("<html><body><meta property='og:image' content='/related.jpg'></body></html>".utf8), response)
        }
        let unavailable = ArticlePreviewClient { _ in throw URLError(.timedOut) }
        #expect(await missingCover.imageURL(for: page) == nil)
        #expect(await unavailable.imageURL(for: page) == nil)
    }
}
