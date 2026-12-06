import Foundation

public enum ArticleBodyBlock: Equatable, Sendable {
    case text(String)
    case html(ArticleBodyHTML)
    case xPost(XPost, fallback: String)
}

public struct ArticleBodyHTML: Equatable, Sendable {
    public let markup: String
    public let fallback: String
    public let images: Set<URL>
}

public enum ArticleBodyText {
    public static func plainText(from input: String) -> String {
        let text = input.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let sourceRange = NSRange(text.startIndex..., in: text)
        let tags = tagPattern.matches(in: text, range: sourceRange)
        let visible = tags.isEmpty ? text : removingMarkup(from: text, tags: tags)

        return decodeEntities(in: visible)
            .replacingOccurrences(of: #"[^\S\n]+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #" *\n *"#, with: "\n", options: .regularExpression)
            .replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func readerBlocks(from input: String, articleURL: URL? = nil,
                                    contentBaseURL: URL? = nil) -> [ArticleBodyBlock] {
        var blocks: [ArticleBodyBlock] = []
        var cursor = input.startIndex
        let baseURL = contentBaseURL ?? articleURL

        for (range, post, hasQuote) in xEmbeds(in: input) {
            blocks += readerSection(input[cursor..<range.lowerBound], baseURL: baseURL)
            blocks.append(.xPost(post, fallback: hasQuote ? plainText(from: String(input[range])) : ""))
            cursor = range.upperBound
        }
        blocks += readerSection(input[cursor...], baseURL: baseURL)

        if let post = articleURL.flatMap(XPost.init(url:)), !blocks.contains(where: { block in
            guard case let .xPost(existing, _) = block else { return false }
            return existing.id == post.id
        }) {
            blocks.append(.xPost(post, fallback: ""))
        }
        return blocks
    }

    public static func readerExcerpt(_ input: String, body: String) -> String? {
        let excerpt = plainText(from: input)
        guard !excerpt.isEmpty else { return nil }
        let shortened = excerpt.replacing(/\s*(?:\[\s*(?:…|\.{3})\s*\]|…|\.{3})\s*$/, with: "")
        let prefix = shortened.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let content = body.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return (content == prefix || shortened != excerpt && content.hasPrefix(prefix)) && !prefix.isEmpty ? nil : excerpt
    }

    private static func readerSection(_ input: Substring, baseURL: URL?) -> [ArticleBodyBlock] {
        if let html = readerHTML(String(input), baseURL: baseURL) { return [.html(html)] }
        return plainText(from: String(input)).components(separatedBy: "\n\n").filter { !$0.isEmpty }.map { paragraph in
            if let post = standalonePost(paragraph) { return .xPost(post, fallback: "") }
            return .text(paragraph)
        }
    }

    private static func standalonePost(_ text: String) -> XPost? {
        guard !text.contains(where: \.isWhitespace), let url = URL(string: text) else { return nil }
        return XPost(url: url)
    }

    private static func xEmbeds(in input: String) -> [(Range<String.Index>, XPost, Bool)] {
        var embeds: [(Range<String.Index>, XPost, Bool)] = []
        var hidden: (name: String, depth: Int, frame: (start: String.Index, post: XPost)?)?
        var quote: (start: String.Index, depth: Int, post: XPost?)?
        var paragraph: (start: String.Index, body: String.Index)?

        for tag in tagPattern.matches(in: input, range: NSRange(input.startIndex..., in: input)) {
            guard let range = Range(tag.range, in: input), let nameRange = Range(tag.range(at: 2), in: input) else { continue }
            let name = input[nameRange].lowercased()
            let closing = tag.range(at: 1).length > 0
            let selfClosing = input[range].hasSuffix("/>")

            if let element = hidden {
                guard name == element.name else { continue }
                if closing && element.depth == 1 {
                    if let frame = element.frame { embeds.append((frame.start..<range.upperBound, frame.post, false)) }
                    hidden = nil
                } else if closing {
                    hidden?.depth -= 1
                } else if !selfClosing && name != "script" && name != "style" {
                    hidden?.depth += 1
                }
            } else if hiddenElements.contains(name) && !closing {
                var frame: (start: String.Index, post: XPost)?
                if name == "iframe", quote == nil, let source = WebMarkup.tagAttributes(input[range])["src"],
                   let post = XPost(iframeSource: source) {
                    frame = (range.lowerBound, post)
                    paragraph = nil
                }
                if selfClosing {
                    if let frame { embeds.append((range, frame.post, false)) }
                } else {
                    hidden = (name, 1, frame)
                }
            } else if let current = quote {
                if name == "blockquote" && closing && current.depth == 1 {
                    if let post = current.post { embeds.append((current.start..<range.upperBound, post, true)) }
                    quote = nil
                } else if name == "blockquote" && !selfClosing {
                    quote?.depth += closing ? -1 : 1
                } else if name == "a" && !closing && current.depth == 1,
                          let href = WebMarkup.tagAttributes(input[range])["href"],
                          let url = URL(string: href), let post = XPost(url: url) {
                    // X's embed markup puts the post permalink after any links in the quoted text.
                    quote?.post = post
                }
            } else if name == "blockquote" && !closing && !selfClosing {
                let classes = WebMarkup.tagAttributes(input[range])["class"]?.split(whereSeparator: \.isWhitespace) ?? []
                if classes.contains("twitter-tweet") || classes.contains("twitter-video") {
                    quote = (range.lowerBound, 1, nil)
                    paragraph = nil
                }
            } else if name == "p" && closing {
                if let paragraph, let post = standalonePost(plainText(from: String(input[paragraph.body..<range.lowerBound]))) {
                    embeds.append((paragraph.start..<range.upperBound, post, false))
                }
                paragraph = nil
            } else if name == "p" && !selfClosing {
                paragraph = (range.lowerBound, range.upperBound)
            }
        }
        return embeds
    }

    private static func readerHTML(_ input: String, baseURL: URL?) -> ArticleBodyHTML? {
        var markup = ""
        var cursor = input.startIndex
        var hidden: (name: String, depth: Int)?
        var images: Set<URL> = []
        var isRich = false

        for tag in tagPattern.matches(in: input, range: NSRange(input.startIndex..., in: input)) {
            guard let range = Range(tag.range, in: input) else { continue }
            if hidden == nil {
                markup += input[cursor..<range.lowerBound].replacingOccurrences(of: "<", with: "&lt;")
            }
            cursor = range.upperBound
            guard let nameRange = Range(tag.range(at: 2), in: input) else { continue }
            let name = input[nameRange].lowercased()
            let closing = tag.range(at: 1).length > 0
            let selfClosing = input[range].hasSuffix("/>")

            if let element = hidden {
                guard name == element.name else { continue }
                if closing && element.depth == 1 { hidden = nil }
                else if closing { hidden?.depth -= 1 }
                else if !selfClosing && name != "script" && name != "style" { hidden?.depth += 1 }
                continue
            }
            if hiddenElements.contains(name) {
                if !closing && !selfClosing { hidden = (name, 1) }
                continue
            }
            guard readerElements.contains(name) else { continue }
            if name == "img" {
                guard !closing else { continue }
                let attributes = WebMarkup.tagAttributes(input[range])
                guard let url = WebMarkup.imageSource(attributes, baseURL: baseURL) else { continue }
                let alt = htmlAttribute(attributes["alt"] ?? "")
                markup += "<img src=\"\(htmlAttribute(url.absoluteString))\" alt=\"\(alt)\">"
                images.insert(url)
                isRich = true
            } else if name == "a" && !closing {
                let attributes = WebMarkup.tagAttributes(input[range])
                if let url = WebMarkup.resolve(attributes["href"], relativeTo: baseURL),
                   url.user() == nil, url.password() == nil {
                    markup += "<a href=\"\(htmlAttribute(url.absoluteString))\">"
                    isRich = true
                } else {
                    markup += "<a>"
                }
            } else {
                markup += closing ? "</\(name)>" : "<\(name)>"
                if !["a", "p", "div", "br", "span"].contains(name) { isRich = true }
            }
        }
        guard isRich else { return nil }
        if hidden == nil { markup += input[cursor...].replacingOccurrences(of: "<", with: "&lt;") }
        return ArticleBodyHTML(markup: markup, fallback: plainText(from: input), images: images)
    }

    private static func htmlAttribute(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    private static func removingMarkup(from text: String, tags: [NSTextCheckingResult]) -> String {
        var result = ""
        var cursor = text.startIndex
        var hiddenElement: String?

        for tag in tags {
            guard let range = Range(tag.range, in: text) else { continue }
            if hiddenElement == nil {
                result += text[cursor..<range.lowerBound].replacingOccurrences(of: "\n", with: " ")
            }
            cursor = range.upperBound

            guard let nameRange = Range(tag.range(at: 2), in: text) else { continue }
            let name = text[nameRange].lowercased()
            let isClosing = tag.range(at: 1).length > 0

            if let hidden = hiddenElement {
                if isClosing && name == hidden {
                    hiddenElement = nil
                }
            } else if hiddenElements.contains(name) {
                if !isClosing && !text[range].hasSuffix("/>") {
                    hiddenElement = name
                }
            } else if name == "br" {
                result += "\n"
            } else if name == "li" && !isClosing {
                result += "\n• "
            } else if paragraphElements.contains(name) {
                result += "\n\n"
            }
        }

        if hiddenElement == nil {
            result += text[cursor...].replacingOccurrences(of: "\n", with: " ")
        }
        return result
    }

    static func decodeEntities(in text: String) -> String {
        let range = NSRange(text.startIndex..., in: text)
        var result = ""
        var cursor = text.startIndex

        for match in entityPattern.matches(in: text, range: range) {
            guard let entityRange = Range(match.range(at: 1), in: text),
                  let completeRange = Range(match.range, in: text),
                  let decoded = decodeEntity(text[entityRange]) else { continue }
            result += text[cursor..<completeRange.lowerBound]
            result += decoded
            cursor = completeRange.upperBound
        }
        result += text[cursor...]
        return result
    }

    private static func decodeEntity(_ entity: Substring) -> String? {
        if !entity.hasPrefix("#") {
            return namedEntities[String(entity)]
        }

        let number = entity.dropFirst()
        let isHex = number.first?.lowercased() == "x"
        let digits = isHex ? number.dropFirst() : number
        guard let value = UInt32(digits, radix: isHex ? 16 : 10),
              let scalar = UnicodeScalar(value),
              value > 0 else { return nil }
        return String(scalar)
    }

    // These fixed expressions recognize tags with quoted attributes and standard entity syntax.
    private static let tagPattern = try! NSRegularExpression(
        pattern: #"<!--[\s\S]*?(?:-->|$)|<![A-Za-z][^>]*>|<(/?)([A-Za-z][A-Za-z0-9:_-]*)(?=[\s/>])(?:[^"'<>]|"[^"]*"|'[^']*')*>"#
    )
    private static let entityPattern = try! NSRegularExpression(
        pattern: #"&(#(?:[xX][0-9A-Fa-f]+|[0-9]+)|[A-Za-z][A-Za-z0-9]*);"#
    )

    private static let hiddenElements: Set<String> = [
        "head", "script", "style", "iframe", "object", "template", "svg", "noscript", "audio", "video", "math",
    ]
    private static let readerElements: Set<String> = [
        "a", "b", "blockquote", "br", "caption", "code", "dd", "del", "div", "dl", "dt", "em", "figcaption",
        "figure", "h1", "h2", "h3", "h4", "h5", "h6", "hr", "i", "img", "ins", "li", "mark", "ol", "p",
        "pre", "ruby", "rp", "rt", "s", "small", "span", "strong", "sub", "sup", "table", "tbody", "td",
        "th", "thead", "tfoot", "tr", "u", "ul",
    ]
    private static let paragraphElements: Set<String> = [
        "article", "aside", "blockquote", "caption", "div", "figure", "figcaption", "footer", "header", "hr",
        "h1", "h2", "h3", "h4", "h5", "h6", "main", "ol", "p", "pre", "section", "ul",
    ]
    private static let namedEntities = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ", "thinsp": " ",
        "ensp": " ", "emsp": " ", "mdash": "—", "ndash": "–", "hellip": "…", "lsquo": "‘", "rsquo": "’",
        "ldquo": "“", "rdquo": "”", "laquo": "«", "raquo": "»", "middot": "·", "bull": "•", "copy": "©",
        "reg": "®", "trade": "™", "yen": "¥", "euro": "€", "pound": "£", "times": "×",
        "eacute": "é", "Eacute": "É", "agrave": "à", "ouml": "ö", "uuml": "ü", "auml": "ä", "szlig": "ß",
    ]
}
