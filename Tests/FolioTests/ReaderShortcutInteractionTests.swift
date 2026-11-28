import AppKit
import FolioCore
import Testing
@testable import Folio

@MainActor
struct ReaderShortcutInteractionTests {
    @Test func distinguishesShiftCommandAndPrintablePunctuation() throws {
        #expect(ReaderShortcutMonitor.keyCandidate(from: try key("J", [.shift])) == "shift+j")
        #expect(ReaderShortcutMonitor.keyCandidate(from: try key("J", [.capsLock])) == "j")
        #expect(ReaderShortcutMonitor.keyCandidate(from: try key("?", [.shift], ignoring: "/")) == "?")
        #expect(ReaderShortcutMonitor.keyCandidate(from: try key("[")) == "[")
        #expect(ReaderShortcutMonitor.keyCandidate(from: try key("k", [.command])) == "cmd+k")
        #expect(ReaderShortcutMonitor.keyCandidate(from: try key("r", [.command])) == nil)
        #expect(ReaderShortcutMonitor.keyCandidate(from: try key("K", [.command, .shift])) == nil)
        #expect(ReaderShortcutMonitor.keyCandidate(from: try key("j", [.option])) == nil)
        #expect(ReaderShortcutMonitor.keyCandidate(from: try key("j", repeatKey: true)) == nil)
    }

    @Test func selectingWithoutOpeningPreservesUnreadStatusAndToggleKeepsSelection() {
        let feed = Subscription(title: "Feed", url: nil)
        let newer = Article(subscriptionID: feed.id, entry: .init(id: "newer", title: "Newer"),
                            receivedAt: Date(timeIntervalSince1970: 2))
        let older = Article(subscriptionID: feed.id, entry: .init(id: "older", title: "Older"),
                            receivedAt: Date(timeIntervalSince1970: 1))
        let library = ReaderLibrary(initial: .init(subscriptions: [feed], articles: [newer, older]), client: FeedClient())
        var selection = ReaderArticleSelection()

        let selected = selection.move(.next, opening: false, in: .all, search: "", order: .oldest, library: library)
        #expect(selected)
        #expect(selection.id == older.id)
        #expect(selection.openID == nil)
        #expect(library.snapshot.articles.allSatisfy { !$0.isRead })

        let opened = selection.toggleOpen(in: library)
        #expect(opened)
        #expect(selection.openID == older.id)
        #expect(library.snapshot.articles.first { $0.id == older.id }?.isRead == true)
        let closed = selection.toggleOpen(in: library)
        #expect(closed)
        #expect(selection.id == older.id)
        #expect(selection.openID == nil)

        let moved = selection.move(.next, opening: true, in: .all, search: "Newer", order: .oldest, library: library)
        #expect(moved)
        #expect(selection.openID == newer.id)
        #expect(library.snapshot.articles.allSatisfy { $0.isRead })
        let movedPastEnd = selection.move(.next, opening: true, in: .all, search: "Newer", order: .oldest, library: library)
        #expect(!movedPastEnd)
    }

    @Test func movingAfterHideContinuesFromTheHiddenArticle() {
        let feed = Subscription(title: "Feed", url: nil)
        let articles = (1...3).map { index in
            Article(subscriptionID: feed.id, entry: .init(id: String(index), title: "Article \(index)"),
                    receivedAt: Date(timeIntervalSince1970: Double(index)))
        }
        let library = ReaderLibrary(initial: .init(subscriptions: [feed], articles: articles), client: FeedClient())
        var selection = ReaderArticleSelection()
        selection.select(articles[1], opening: true, in: library)

        let hidden = selection.hide(in: .all, library: library)
        #expect(hidden)
        #expect(selection.id == nil)
        #expect(selection.openID == nil)
        #expect(!library.articles(in: .all).contains { $0.id == articles[1].id })
        let moved = selection.move(.next, opening: false, in: .all, search: "", order: .oldest, library: library)
        #expect(moved)
        #expect(selection.id == articles[2].id)
    }

    private func key(_ characters: String, _ flags: NSEvent.ModifierFlags = [], ignoring: String? = nil,
                     repeatKey: Bool = false) throws -> NSEvent {
        try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                                     timestamp: 0, windowNumber: 0, context: nil, characters: characters,
                                     charactersIgnoringModifiers: ignoring ?? characters,
                                     isARepeat: repeatKey, keyCode: 0))
    }
}
