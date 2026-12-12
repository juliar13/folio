import Foundation

public struct ArticlePreviewClient: Sendable {
    private let load: FeedClient.Transport

    public static let shared: Self = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForResource = 5
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        let session = URLSession(configuration: configuration)
        return Self { request in
            let (bytes, response) = try await session.bytes(for: request)
            guard let type = response.mimeType, ["text/html", "application/xhtml+xml"].contains(type) else {
                return (Data(), response)
            }
            var prefix = Data()
            for try await byte in bytes {
                prefix.append(byte)
                if prefix.count == 1024 * 1024 { break }
            }
            return (prefix, response)
        }
    }()

    init(load: @escaping FeedClient.Transport) {
        self.load = load
    }

    public func imageURL(for articleURL: URL) async -> URL? {
        guard WebMarkup.isWebURL(articleURL), articleURL.user == nil, articleURL.password == nil else { return nil }
        var request = URLRequest(url: articleURL, timeoutInterval: 5)
        request.setValue("text/html, application/xhtml+xml", forHTTPHeaderField: "Accept")
        guard let (data, response) = try? await load(request), !Task.isCancelled,
              let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let url = http.url, WebMarkup.isWebURL(url),
              ["text/html", "application/xhtml+xml"].contains(http.mimeType ?? "") else { return nil }
        let html = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? ""
        return WebMarkup.articleImage(in: html, baseURL: url)
    }
}
