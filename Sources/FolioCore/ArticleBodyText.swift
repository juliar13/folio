import Foundation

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
        "head", "script", "style", "iframe", "object", "template", "svg", "noscript", "audio", "video",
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
