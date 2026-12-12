import Foundation

public enum SharedLibraryError: LocalizedError {
    case unavailable
    case missingKey
    case unauthorized
    case rejected(String)

    public var errorDescription: String? {
        switch self {
        case .unavailable: "共通サーバーに接続できません。"
        case .missingKey: "保存した接続キーを読み込めません。接続設定で再入力してください。"
        case .unauthorized: "「設定」の「共通サーバー」で接続キーを確認してください。"
        case .rejected(let message): message
        }
    }
}

public protocol SharedLibraryTransport: Sendable {
    func state(after knownRevision: Int?) async throws -> SharedLibraryResponse
    func execute(_ command: SharedLibraryCommand) async throws -> SharedLibraryResponse
}

public struct SharedLibraryResponse: Decodable, Sendable {
    let revision: Int
    let snapshot: LibrarySnapshot?
    var subscriptionID: UUID?
    var added: Int?
    var skipped: Int?
    var warning: String?
}

public struct SharedLibraryCommand: Encodable, Sendable {
    let operation: String
    var articleID: String?
    var value: Bool?
    var ids: [String]?
    var key: String?
    var id: UUID?
    var url: String?
    var folder: String?
    var name: String?
    var xml: String?
}

public struct SharedLibraryClient: SharedLibraryTransport {
    private let endpoint: URL
    private let key: String?
    private let session: URLSession

    public init(endpoint: URL, key: String?) {
        self.endpoint = endpoint
        self.key = key?.trimmingCharacters(in: .whitespacesAndNewlines)
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.waitsForConnectivity = false
        config.timeoutIntervalForResource = 120
        session = URLSession(configuration: config, delegate: LocalSessionDelegate(), delegateQueue: nil)
    }

    public static func endpoint(_ address: String) -> URL? {
        guard var components = URLComponents(string: address.trimmingCharacters(in: .whitespacesAndNewlines)),
              let host = components.host, let scheme = components.scheme?.lowercased(),
              ["http", "https"].contains(scheme), components.user == nil, components.password == nil,
              components.query == nil, components.fragment == nil,
              ["", "/"].contains(components.path),
              components.port.map({ (1...65535).contains($0) }) ?? true else { return nil }
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        let ip = parts.compactMap { part -> UInt8? in
            guard let value = UInt8(part), String(value) == part else { return nil }
            return value
        }
        let privateIPv4 = ip.count == 4 && (
            ip[0] == 10 || (ip[0] == 172 && (16...31).contains(ip[1])) || (ip[0] == 192 && ip[1] == 168)
        )
        guard privateIPv4 || host == "127.0.0.1" || host.lowercased() == "localhost" else { return nil }
        components.scheme = scheme
        components.host = host.lowercased() == "localhost" ? "127.0.0.1" : host
        components.path = ""
        return components.url
    }

    public func state(after knownRevision: Int?) async throws -> SharedLibraryResponse {
        var url = URLComponents(url: endpoint.appending(path: "api/library"), resolvingAgainstBaseURL: false)!
        if let knownRevision { url.queryItems = [URLQueryItem(name: "revision", value: String(knownRevision))] }
        let request = URLRequest(url: url.url!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 4)
        return try await send(request)
    }

    public func execute(_ command: SharedLibraryCommand) async throws -> SharedLibraryResponse {
        var request = URLRequest(url: endpoint.appending(path: "api/commands"),
                                 cachePolicy: .reloadIgnoringLocalCacheData,
                                 timeoutInterval: command.operation == "refresh" ? 120 : 15)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(command)
        return try await send(request)
    }

    private func send(_ input: URLRequest) async throws -> SharedLibraryResponse {
        guard let key, !key.isEmpty else { throw SharedLibraryError.missingKey }
        var request = input
        request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw SharedLibraryError.unavailable }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        switch http.statusCode {
        case 200: return try decoder.decode(SharedLibraryResponse.self, from: data)
        case 401, 403: throw SharedLibraryError.unauthorized
        case 400..<500:
            let problem = try? decoder.decode(Problem.self, from: data)
            throw SharedLibraryError.rejected(problem?.error ?? "共通サーバーが操作を受け付けませんでした。")
        default: throw SharedLibraryError.unavailable
        }
    }

    private struct Problem: Decodable { let error: String }
}

private final class LocalSessionDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        nil
    }
}
