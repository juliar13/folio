import Foundation

public struct XPost: Equatable, Sendable {
    public let id: String
    public let url: URL

    private static let postHosts: Set<String> = [
        "x.com", "www.x.com", "mobile.x.com", "twitter.com", "www.twitter.com", "mobile.twitter.com",
    ]
    private static let platformHosts: Set<String> = ["platform.x.com", "platform.twitter.com"]

    public init?(url: URL) {
        guard let parts = Self.webComponents(url), let host = parts.host?.lowercased(),
              Self.postHosts.contains(host) else { return nil }
        let path = parts.percentEncodedPath

        if let match = path.wholeMatch(of: #/\/i\/(?:web\/)?status\/([0-9]{1,20})(?:\/video\/[0-9]+)?\/?/#) {
            self.init(id: String(match.1))
        } else if let match = path.wholeMatch(of: #/\/([A-Za-z0-9_]{1,15})\/status\/([0-9]{1,20})(?:\/video\/[0-9]+)?\/?/#) {
            self.init(id: String(match.2), account: String(match.1))
        } else {
            return nil
        }
    }

    init?(iframeSource: String) {
        let source = iframeSource.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: source.hasPrefix("//") ? "https:\(source)" : source),
              let parts = Self.webComponents(url), let host = parts.host?.lowercased() else { return nil }

        if Self.platformHosts.contains(host), parts.percentEncodedPath == "/embed/Tweet.html",
           let id = parts.queryItems?.first(where: { $0.name == "id" })?.value,
           id.wholeMatch(of: /[0-9]{1,20}/) != nil {
            self.init(id: id)
        } else if Self.postHosts.contains(host),
                  let match = parts.percentEncodedPath.wholeMatch(of: #/\/i\/videos\/tweet\/([0-9]{1,20})\/?/#) {
            self.init(id: String(match.1))
        } else {
            return nil
        }
    }

    private init(id: String, account: String = "i/web") {
        self.id = id
        url = URL(string: "https://x.com/\(account)/status/\(id)")!
    }

    private static func webComponents(_ url: URL) -> URLComponents? {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: true),
              let scheme = parts.scheme?.lowercased(), ["https", "http"].contains(scheme),
              parts.user == nil, parts.password == nil, parts.port == nil else { return nil }
        return parts
    }
}
