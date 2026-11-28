import Foundation
import Testing
@testable import FolioCore

@MainActor
struct ReaderFolderTests {
    @Test func loadsExistingFoldersAndPersistsAnEmptyFolderAfterMovingTheLastFeed() throws {
        let file = temporaryFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let source = Subscription(title: "Feed", url: nil, category: "既存")
        let oldData = try JSONSerialization.data(withJSONObject: [
            "subscriptions": JSONSerialization.jsonObject(with: JSONEncoder().encode([source])),
            "articles": []
        ])
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try oldData.write(to: file)

        let library = ReaderLibrary(fileURL: file, client: FeedClient())
        #expect(library.categories == ["既存"])
        try library.createFolder("  新規\n")
        #expect(library.articles(in: .category("新規")).isEmpty)
        try library.setCategory("新規", for: source.id)

        let restored = ReaderLibrary(fileURL: file, client: FeedClient())
        #expect(Set(restored.categories) == ["既存", "新規"])
        #expect(restored.snapshot.subscriptions.first?.category == "新規")
        restored.unsubscribe(source.id)
        #expect(Set(ReaderLibrary(fileURL: file, client: FeedClient()).categories) == ["既存", "新規"])
    }

    @Test func renamesAFolderAndUngroupsItsFeedsOnDeletionWithoutLosingArticleState() throws {
        let file = temporaryFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let first = Subscription(title: "First", url: nil, category: "制作")
        let second = Subscription(title: "Second", url: nil, category: "制作")
        let separate = Subscription(title: "Separate", url: nil, category: "日々")
        let saved = Article(subscriptionID: first.id, entry: .init(id: "saved", title: "Saved"), isRead: true, isSaved: true)
        let unread = Article(subscriptionID: second.id, entry: .init(id: "unread", title: "Unread"))
        let library = ReaderLibrary(fileURL: file, initial: .init(
            subscriptions: [first, second, separate], articles: [saved, unread]
        ), client: FeedClient())

        try library.renameFolder("制作", to: "  資料 ")
        #expect(Set(library.categories) == ["資料", "日々"])
        #expect(library.snapshot.subscriptions.map(\.category) == ["資料", "資料", "日々"])
        #expect(library.articles(in: .category("資料")) == [unread])
        #expect(library.unreadCount(in: .category("制作")) == 0)

        try library.deleteFolder("資料")
        let restored = ReaderLibrary(fileURL: file, client: FeedClient())
        #expect(restored.categories == ["日々"])
        #expect(restored.snapshot.subscriptions.map(\.id) == [first.id, second.id, separate.id])
        #expect(restored.snapshot.subscriptions.map(\.category) == ["", "", "日々"])
        #expect(restored.articles(in: .saved) == [saved])
        #expect(restored.articles(in: .unread) == [unread])
    }

    @Test func rejectsBlankAndDuplicateNamesWithoutChangingTheLibrary() throws {
        let library = ReaderLibrary(client: FeedClient())
        try library.createFolder("First")
        try library.createFolder("Second")
        let before = library.snapshot

        #expect(throws: LibraryError.invalidFolderName) { try library.createFolder(" \n ") }
        #expect(throws: LibraryError.folderAlreadyExists) { try library.createFolder(" First ") }
        #expect(throws: LibraryError.invalidFolderName) { try library.renameFolder("First", to: " ") }
        #expect(throws: LibraryError.folderAlreadyExists) { try library.renameFolder("First", to: "Second") }
        #expect(throws: LibraryError.folderNotFound) { try library.renameFolder("Old", to: "New") }
        try library.renameFolder("First", to: " First ")
        #expect(library.snapshot == before)

        try library.renameFolder("First", to: "Renamed")
        #expect(Set(library.categories) == ["Renamed", "Second"])
    }

    @Test func failedFolderWriteLeavesOriginalFolderAndMembershipIntact() throws {
        let file = temporaryFile()
        let blocked = file.deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: blocked) }
        let source = Subscription(title: "Feed", url: nil, category: "既存")
        let library = ReaderLibrary(fileURL: file, initial: .init(subscriptions: [source]), client: FeedClient())
        try Data().write(to: blocked)

        #expect(throws: LibraryError.persistenceUnavailable) { try library.renameFolder("既存", to: "新規") }
        #expect(throws: LibraryError.persistenceUnavailable) { try library.deleteFolder("既存") }
        #expect(library.categories == ["既存"])
        #expect(library.snapshot.subscriptions == [source])
    }

    private func temporaryFile() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("Library.json")
    }
}
