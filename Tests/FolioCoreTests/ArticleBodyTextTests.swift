import Foundation
import Testing
import FolioCore

@Suite("Article body text")
struct ArticleBodyTextTests {
    @Test("Keeps paragraphs, line breaks, and list labels")
    func paragraphsAndLists() {
        let html = """
        <h2>見出し</h2>
        <p>これは<strong>本文</strong>です。<br/>次の行</p>
        <ul><li>紅茶</li><li>珈琲</li></ul>
        """

        #expect(ArticleBodyText.plainText(from: html) == "見出し\n\nこれは本文です。\n次の行\n\n• 紅茶\n• 珈琲")
    }

    @Test("Treats embedded resources and inactive markup as inert")
    func removesEmbeddedResources() {
        let html = """
        <!-- internal note -->
        <style>p { display: none }</style>
        <p>Read <a href="https://example.com/?t=a>b">the story</a>.</p>
        <script>window.console.log('hidden')</script>
        <iframe src="https://example.com/embed">fallback</iframe>
        <img src="https://example.com/pixel.gif" alt="hidden">
        """

        #expect(ArticleBodyText.plainText(from: html) == "Read the story.")
    }

    @Test("Decodes common and numeric entities one layer at a time")
    func decodesEntities() {
        let html = "<p>&ldquo;A&nbsp;&amp;&nbsp;B&rdquo; &#x1F331; &#26085; &amp;lt; &unknown;</p>"

        #expect(ArticleBodyText.plainText(from: html) == "“A & B” 🌱 日 &lt; &unknown;")
    }

    @Test("Plain text preserves explicit line and paragraph breaks")
    func preservesPlainText() {
        #expect(ArticleBodyText.plainText(from: "  2 < 3\r\nNext line\n\n New paragraph  ")
            == "2 < 3\nNext line\n\nNew paragraph")
    }

    @Test func keepsXEmbedsInOrderWithFallbackText() throws {
        let html = """
        <p>動画の前</p>
        <blockquote data-conversation="none" class="twitter-tweet" data-lang="ja">
          <p>動画の説明 <a href="https://twitter.com/other/status/99">引用元</a></p>
          — 動画の投稿者 <a href="https://x.com/creator/status/1811674746838483273?ref_src=twsrc%5Etfw">投稿日</a>
        </blockquote>
        <script async src="https://platform.twitter.com/widgets.js"></script>
        <p>動画の間</p>
        <iframe src="//platform.twitter.com/embed/Tweet.html?theme=light&amp;id=42"></iframe>
        <p>動画の後</p>
        """
        let first = try #require(XPost(url: URL(string: "https://x.com/creator/status/1811674746838483273")!))
        let second = try #require(XPost(url: URL(string: "https://x.com/i/web/status/42")!))

        #expect(ArticleBodyText.readerBlocks(from: html) == [
            .text("動画の前"), .xPost(first, fallback: "動画の説明 引用元\n\n— 動画の投稿者 投稿日"),
            .text("動画の間"), .xPost(second, fallback: ""), .text("動画の後"),
        ])
        #expect(ArticleBodyText.plainText(from: html).contains("動画の説明 引用元"))
    }

    @Test func recognizesStandalonePostLinksAndDoesNotDuplicateAnArticlePost() throws {
        let html = """
        <p><a href="https://twitter.com/creator/status/42?ref_src=feed">https://twitter.com/creator/status/42/video/1</a></p>
        <p>この<a href="https://x.com/creator/status/7">参考リンク</a>を読む。</p>
        <p>https://x.com/creator/status/17</p>
        """
        let articleURL = URL(string: "https://mobile.twitter.com/creator/status/42?s=20")!
        let first = try #require(XPost(url: articleURL))
        let second = try #require(XPost(url: URL(string: "https://x.com/creator/status/17")!))

        #expect(first.id == "42")
        #expect(first.url.absoluteString == "https://x.com/creator/status/42")
        let blocks = ArticleBodyText.readerBlocks(from: html, articleURL: articleURL)
        try #require(blocks.count == 3)
        #expect(blocks.first == .xPost(first, fallback: ""))
        #expect(blocks.last == .xPost(second, fallback: ""))
        if case let .html(link) = blocks[1] {
            #expect(link.markup.contains(#"<a href="https://x.com/creator/status/7">参考リンク</a>"#))
        } else {
            Issue.record("Expected a clickable reference")
        }
        #expect(ArticleBodyText.readerBlocks(from: "", articleURL: articleURL) == [.xPost(first, fallback: "")])
    }

    @Test func omitsInactiveMarkupAndKeepsUnrelatedLinksOutsideXPlayers() throws {
        let html = """
        <!-- <blockquote class="twitter-video"><a href="https://x.com/a/status/1">hidden</a></blockquote> -->
        <template><iframe src="https://platform.twitter.com/embed/Tweet.html?id=2"></iframe></template>
        <script>let html = '<blockquote class="twitter-tweet"><a href="https://x.com/a/status/3">hidden</a></blockquote>';</script>
        <blockquote class="twitter-video"><a href="https://x.com.example.org/a/status/4">偽の投稿</a></blockquote>
        <iframe src="https://platform.twitter.com.example.org/embed/Tweet.html?id=5"></iframe>
        <iframe src="https://platform.twitter.com/embed/Tweet.html?id=6%26theme=dark"></iframe>
        <p>https://x.com/a/status/7/photo/1</p>
        <p>https://x.com/a/status/8?s=20 を参照。</p>
        <p>本文</p>
        """

        let blocks = ArticleBodyText.readerBlocks(from: html)
        let block = try #require(blocks.first)
        #expect(blocks.count == 1)
        if case let .html(body) = block {
            #expect(body.fallback == "偽の投稿\n\nhttps://x.com/a/status/7/photo/1\n\nhttps://x.com/a/status/8?s=20 を参照。\n\n本文")
            #expect(!body.markup.contains("hidden"))
            #expect(!body.markup.contains("iframe"))
        } else {
            Issue.record("Expected a regular quotation")
        }
    }

    @Test func hidesAnExcerptThatRepeatsTheLead() {
        let body = "記事の冒頭です。\n\n2段落目"
        #expect(ArticleBodyText.readerExcerpt("記事の冒頭 […]", body: body) == nil)
        #expect(ArticleBodyText.readerExcerpt(body, body: body) == nil)
        #expect(ArticleBodyText.readerExcerpt("別の要旨", body: body) == "別の要旨")
        #expect(ArticleBodyText.readerExcerpt("抜粋のみ", body: "") == "抜粋のみ")
    }
}
