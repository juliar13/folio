import AppKit
import Foundation
import ImageIO

public actor FaviconClient {
    public static let shared: FaviconClient = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.timeoutIntervalForRequest = 5
        configuration.timeoutIntervalForResource = 10
        let session = URLSession(configuration: configuration)
        return FaviconClient(transport: { try await session.data(for: $0) })
    }()

    private let transport: FeedClient.Transport
    private var cache: [URL: CGImage] = [:]
    private var pending: [URL: Task<CGImage?, Never>] = [:]

    init(transport: @escaping FeedClient.Transport) {
        self.transport = transport
    }

    public static func page(for subscription: Subscription) -> URL? {
        guard let feed = subscription.url else { return nil }
        if let website = subscription.websiteURL, isWebAddress(website) {
            var components = URLComponents(url: website, resolvingAgainstBaseURL: true)
            components?.fragment = nil
            return components?.url
        }
        return origin(of: feed)
    }

    public func icon(for page: URL) async -> CGImage? {
        if let image = cache[page] { return image }
        if let task = pending[page] { return await task.value }

        let transport = self.transport
        let task = Task { await Self.findIcon(for: page, transport: transport) }
        pending[page] = task
        let image = await task.value
        cache[page] = image
        pending[page] = nil
        return image
    }

    private static func findIcon(for page: URL, transport: FeedClient.Transport) async -> CGImage? {
        let result = await request(page, accepting: "text/html, application/xhtml+xml", transport: transport)
        let finalPage = result?.1.url ?? page
        var candidates: [URL] = []
        if let data = result?.0 {
            let head = data.prefix(256 * 1024)
            let html = String(data: head, encoding: .utf8) ?? String(data: head, encoding: .isoLatin1) ?? ""
            candidates = WebMarkup.iconLinks(in: html, baseURL: finalPage)
        }
        if let root = origin(of: finalPage) {
            candidates.append(root.appendingPathComponent("favicon.ico"))
        }

        var seen: Set<URL> = []
        for url in candidates where seen.insert(url).inserted {
            guard let (data, response) = await request(url, accepting: "image/*", transport: transport),
                  data.count <= 2 * 1024 * 1024 else { continue }
            let isSVG = response.mimeType == "image/svg+xml" || response.url?.pathExtension.lowercased() == "svg"
            if let image = thumbnail(from: data, isSVG: isSVG) { return image }
        }
        return nil
    }

    private static func request(_ url: URL, accepting: String, transport: FeedClient.Transport)
        async -> (Data, HTTPURLResponse)? {
        guard isWebAddress(url) else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 5)
        request.setValue(accepting, forHTTPHeaderField: "Accept")
        guard let (data, response) = try? await transport(request),
              let response = response as? HTTPURLResponse, (200..<300).contains(response.statusCode),
              response.url.map(isWebAddress) == true else { return nil }
        return (data, response)
    }

    private static func thumbnail(from data: Data, isSVG: Bool) -> CGImage? {
        let maxSize = 48
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxSize,
        ] as CFDictionary
        if let source = CGImageSourceCreateWithData(data as CFData, nil),
           let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options) {
            return image
        }
        guard isSVG, let image = NSImage(data: data), image.isValid else { return nil }
        let size = image.size
        let longSide = max(size.width, size.height)
        guard longSide.isFinite, longSide > 0 else { return nil }
        let scale = CGFloat(maxSize) / longSide
        var rect = NSRect(x: 0, y: 0, width: size.width * scale, height: size.height * scale)
        return image.cgImage(forProposedRect: &rect, context: nil, hints: nil)
    }

    private static func origin(of url: URL) -> URL? {
        guard isWebAddress(url), var components = URLComponents(url: url, resolvingAgainstBaseURL: true)
        else { return nil }
        components.path = "/"
        components.query = nil
        components.fragment = nil
        return components.url
    }

    private static func isWebAddress(_ url: URL) -> Bool {
        WebMarkup.isWebURL(url) && url.user() == nil && url.password() == nil
    }
}
