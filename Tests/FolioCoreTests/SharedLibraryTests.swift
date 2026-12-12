import Foundation
import Testing
@testable import FolioCore

@MainActor
struct SharedLibraryTests {
    @Test(arguments: [nil, "", "  \n"] as [String?])
    func missingKeyDoesNotAttemptAConnectionOrReportARejectedKey(key: String?) async throws {
        let endpoint = try #require(SharedLibraryClient.endpoint("http://127.0.0.1:1"))
        let reader = ReaderLibrary(shared: SharedLibraryClient(endpoint: endpoint, key: key))
        await reader.syncSharedLibrary()
        #expect(reader.sharedConnection == .unavailable("保存した接続キーを読み込めません。接続設定で再入力してください。"))
        #expect(!reader.canBrowse)
    }

    @Test func savesToServerBeforeChangingReadStateAndReloadsChangesFromWeb() async throws {
        let server = SharedServerFixture()
        let reader = ReaderLibrary(shared: server)
        await reader.syncSharedLibrary()
        let id = try #require(reader.snapshot.articles.first?.id)
        #expect(reader.canBrowse)
        #expect(reader.unreadCount(in: .unread) == 1)
        try await reader.setSharedRead(id, read: true)
        #expect(reader.snapshot.articles.first?.isRead == true)
        await server.changeReadFromWeb(false)
        await reader.syncSharedLibrary()
        #expect(reader.snapshot.articles.first?.isRead == false)
        #expect(reader.unreadCount(in: .unread) == 1)
    }

    @Test func connectionFailureClearsContentAndReconnectDoesNotReplayWrites() async throws {
        let server = SharedServerFixture()
        let reader = ReaderLibrary(shared: server)
        #expect(!reader.canBrowse)
        await reader.syncSharedLibrary()
        let id = try #require(reader.snapshot.articles.first?.id)
        await server.setAvailable(false)
        await #expect(throws: SharedLibraryError.self) { try await reader.setSharedRead(id, read: true) }
        #expect(reader.snapshot.articles.isEmpty)
        #expect(!reader.canBrowse)
        await server.setAvailable(true)
        await reader.syncSharedLibrary()
        #expect(reader.canBrowse)
        #expect(reader.snapshot.articles.first?.isRead == false)
        #expect(await server.savedWrites == 0)
    }

    @Test func restrictsSharedEndpointToLoopbackAndPrivateIPv4() throws {
        #expect(SharedLibraryClient.endpoint("http://127.0.0.1:8787") != nil)
        #expect(SharedLibraryClient.endpoint("http://192.168.0.4:8787/") != nil)
        #expect(SharedLibraryClient.endpoint("https://example.com") == nil)
        #expect(SharedLibraryClient.endpoint("http://192.168.0.4:8787/bad") == nil)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["FOLIO_TEST_SERVER"] != nil))
    func matchesTheWebServerWireFormat() async throws {
        let address = try #require(ProcessInfo.processInfo.environment["FOLIO_TEST_SERVER"])
        let token = try #require(ProcessInfo.processInfo.environment["FOLIO_TEST_KEY"])
        let endpoint = try #require(SharedLibraryClient.endpoint(address))
        let client = SharedLibraryClient(endpoint: endpoint, key: token)
        let first = try await client.state(after: nil)
        let snapshot = try #require(first.snapshot)
        let article = try #require(snapshot.articles.first)
        #expect(article.entry.title == "共通 API の記事")
        #expect(article.receivedAt == Date(timeIntervalSince1970: 1_800_000_000))
        #expect(article.originalListDate == article.receivedAt)
        #expect(!snapshot.ignoreUpdatedArticles)
        #expect(try await client.state(after: first.revision).snapshot == nil)
        let response = try await client.execute(.init(operation: "read", articleID: article.id, value: true))
        #expect(response.snapshot?.articles.first?.isRead == true)
        let reader = ReaderLibrary(shared: client)
        await reader.syncSharedLibrary()
        try await reader.setIgnoreUpdatedArticles(true)
        #expect(reader.snapshot.ignoreUpdatedArticles)
    }
}

private actor SharedServerFixture: SharedLibraryTransport {
    private var available = true
    private var revision = 1
    private var snapshot: LibrarySnapshot
    private(set) var savedWrites = 0

    init() {
        let feed = Subscription(title: "Folio", url: URL(string: "https://example.org/"))
        snapshot = LibrarySnapshot(subscriptions: [feed], articles: [
            Article(subscriptionID: feed.id, entry: FeedEntry(id: "a", title: "記事"))
        ])
    }

    func setAvailable(_ value: Bool) { available = value }

    func changeReadFromWeb(_ value: Bool) {
        revision += 1
        snapshot.articles[0].isRead = value
    }

    func state(after knownRevision: Int?) throws -> SharedLibraryResponse {
        guard available else { throw SharedLibraryError.unavailable }
        return .init(revision: revision, snapshot: knownRevision == revision ? nil : snapshot)
    }

    func execute(_ command: SharedLibraryCommand) throws -> SharedLibraryResponse {
        guard available else { throw SharedLibraryError.unavailable }
        if command.operation == "read", let value = command.value {
            changeReadFromWeb(value)
            savedWrites += 1
        }
        return .init(revision: revision, snapshot: snapshot)
    }
}
