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
}
