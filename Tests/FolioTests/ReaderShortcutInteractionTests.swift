import AppKit
import FolioCore
import SwiftUI
import Testing
@testable import Folio

@MainActor
@Suite(.serialized, .timeLimit(.minutes(1)))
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

    @Test func reportsReachedEndOnlyWhenMovingPastTheLastArticleFromAnActiveAnchor() {
        let feed = Subscription(title: "Feed", url: nil, category: "Tech")
        let first = Article(subscriptionID: feed.id, entry: .init(id: "1", title: "First"),
                            receivedAt: Date(timeIntervalSince1970: 2))
        let last = Article(subscriptionID: feed.id, entry: .init(id: "2", title: "Last"),
                           receivedAt: Date(timeIntervalSince1970: 1))
        let emptyLibrary = ReaderLibrary(initial: .init(subscriptions: [feed], articles: []), client: FeedClient())
        var emptySelection = ReaderArticleSelection()
        #expect(emptySelection.moveOutcome(.next, opening: true, in: .subscription(feed.id),
                                           search: "", order: .newest, library: emptyLibrary) == .none)

        let library = ReaderLibrary(initial: .init(subscriptions: [feed], articles: [first, last]), client: FeedClient())
        var selection = ReaderArticleSelection()
        #expect(selection.moveOutcome(.next, opening: true, in: .subscription(feed.id),
                                      search: "", order: .newest, library: library) == .moved)
        #expect(selection.moveOutcome(.previous, opening: true, in: .subscription(feed.id),
                                      search: "", order: .newest, library: library) == .none)
        #expect(selection.moveOutcome(.next, opening: true, in: .subscription(feed.id),
                                      search: "", order: .newest, library: library) == .moved)
        #expect(selection.id == last.id)
        #expect(selection.moveOutcome(.next, opening: true, in: .subscription(feed.id),
                                      search: "", order: .newest, library: library) == .reachedEnd)
        #expect(selection.moveOutcome(.next, opening: false, in: .subscription(feed.id),
                                      search: "NoMatch", order: .newest, library: library) == .none)
    }

    @Test func showsLastArticleToastOnlyInSubscriptionFeedsAndFolders() async throws {
        let suite = "FolioLastArticleToastTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let feed = Subscription(title: "制作ノート", url: nil, category: "技術")
        let newer = Article(subscriptionID: feed.id, entry: .init(id: "newer", title: "新しい記事"),
                            receivedAt: Date(timeIntervalSince1970: 2))
        let older = Article(subscriptionID: feed.id, entry: .init(id: "older", title: "最後の記事"),
                            receivedAt: Date(timeIntervalSince1970: 1))
        let library = ReaderLibrary(initial: .init(subscriptions: [feed], articles: [newer, older], lastRefresh: .now),
                                    client: FeedClient())
        let reader = ReaderWindow(library: library, navigation: ReaderNavigation(),
                                  shortcuts: ReaderShortcuts(defaults: defaults), showsSidebar: .constant(true))
            .defaultAppStorage(defaults)
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 960, height: 600),
                              styleMask: .titled, backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView: reader)
        window.makeKeyAndOrderFront(nil)
        defer { window.orderOut(nil) }
        window.contentView?.layoutSubtreeIfNeeded()

        let monitor = try #require(descendant(in: window.contentView) { $0 as? ReaderShortcutMonitor.MonitorView })
        // In "すべての記事" (.all), moving past the end does not show the toast.
        #expect(monitor.handle?(.nextArticle) == true)
        #expect(monitor.handle?(.nextArticle) == true)
        await flushUI(in: window)
        let baseline = try toastRegionImage(in: window)
        #expect(monitor.handle?(.nextArticle) == false)
        await flushUI(in: window)
        #expect(try toastRegionImage(in: window) == baseline)

        // Move to folder "技術" (.category), then try moving past the last article.
        #expect(monitor.handle?(.nextFeed) == true)
        await flushUI(in: window)
        let folderWithoutToast = try toastRegionImage(in: window)
        #expect(monitor.handle?(.nextArticle) == true)
        await flushUI(in: window)
        #expect(try toastRegionImage(in: window) != folderWithoutToast)

        // Moving back to the previous article dismisses the toast immediately.
        #expect(monitor.handle?(.previousArticle) == true)
        await flushUI(in: window)
        #expect(try toastRegionImage(in: window) == folderWithoutToast)

        // Move to individual feed "制作ノート" (.subscription) and check `n` (selectNextArticle) at the end.
        #expect(monitor.handle?(.nextFeed) == true)
        #expect(monitor.handle?(.selectNextArticle) == true)
        await flushUI(in: window)
        let feedWithoutToast = try toastRegionImage(in: window)
        #expect(monitor.handle?(.selectNextArticle) == true)
        await flushUI(in: window)
        #expect(try toastRegionImage(in: window) != feedWithoutToast)
    }

    private func flushUI(in window: NSWindow) async {
        await Task.yield()
        try? await Task.sleep(for: .milliseconds(250))
        window.contentView?.layoutSubtreeIfNeeded()
    }

    private func toastRegionImage(in window: NSWindow) throws -> Data {
        let hosting = try #require(window.contentView)
        hosting.layoutSubtreeIfNeeded()
        let bitmap = try #require(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
        hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
        let scale = CGFloat(bitmap.pixelsWide) / hosting.bounds.width
        let region = CGRect(
            x: (hosting.bounds.midX - 140) * scale,
            y: (hosting.bounds.height - 90) * scale,
            width: 280 * scale,
            height: 80 * scale
        )
        let cropped = try #require(bitmap.cgImage?.cropping(to: region))
        return try #require(NSBitmapImageRep(cgImage: cropped).tiffRepresentation)
    }

    private func descendant<Result>(in view: NSView?, matching: (NSView) -> Result?) -> Result? {
        guard let view else { return nil }
        if let match = matching(view) { return match }
        for subview in view.subviews {
            if let match = descendant(in: subview, matching: matching) { return match }
        }
        return nil
    }

    private func key(_ characters: String, _ flags: NSEvent.ModifierFlags = [], ignoring: String? = nil,
                     repeatKey: Bool = false) throws -> NSEvent {
        try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                                     timestamp: 0, windowNumber: 0, context: nil, characters: characters,
                                     charactersIgnoringModifiers: ignoring ?? characters,
                                     isARepeat: repeatKey, keyCode: 0))
    }
}
