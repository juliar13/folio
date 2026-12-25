import AppKit
import FolioCore
import SwiftUI
import Testing
@testable import Folio

@MainActor
@Suite(.serialized, .timeLimit(.minutes(1)))
struct ArticleListPaneTests {
    @Test(arguments: [
        (query: "", isRead: false, enabled: true),
        (query: "記事", isRead: false, enabled: false),
        (query: "", isRead: true, enabled: false),
    ])
    func markAllReadIsBesideTheArticleCount(query: String, isRead: Bool, enabled: Bool) async throws {
        let article = Article(subscriptionID: UUID(), entry: .init(id: "1", title: "記事"), isRead: isRead)
        var count = 0
        _ = NSApplication.shared
        let bounds = NSRect(x: 0, y: 0, width: 240, height: 460)
        let window = NSWindow(contentRect: bounds, styleMask: .borderless, backing: .buffered, defer: false)
        let hosting = NSHostingView(rootView: Pane(articles: [article], query: query) { count += 1 })
        window.contentView = hosting
        window.makeKeyAndOrderFront(nil)
        defer { window.orderOut(nil) }
        hosting.layoutSubtreeIfNeeded()

        try clickMarkAllRead(in: window)
        try await Task.sleep(for: .milliseconds(50))
        #expect(count == (enabled ? 1 : 0))
    }

    @Test func buttonAndShortcutRequireConfirmationBeforeMarkingOnlyTheSelectedFeedRead() async throws {
        let suite = "FolioMarkAllReadTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(240.0, forKey: "ReaderArticleListWidth")
        let first = Subscription(title: "確認対象の長いフィード名", url: nil)
        let second = Subscription(title: "別のフィード", url: nil)
        let articles = [first, second].map { Article(subscriptionID: $0.id, entry: .init(id: "1", title: "記事")) }
        let library = ReaderLibrary(initial: .init(subscriptions: [first, second], articles: articles,
                                                    lastRefresh: .now), client: FeedClient())
        let reader = ReaderWindow(library: library, navigation: ReaderNavigation(),
                                  shortcuts: ReaderShortcuts(defaults: defaults), showsSidebar: .constant(false))
            .defaultAppStorage(defaults)
        _ = NSApplication.shared
        let bounds = NSRect(x: 0, y: 0, width: 900, height: 600)
        let window = NSWindow(contentRect: bounds, styleMask: .titled, backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView: reader)
        window.makeKeyAndOrderFront(nil)
        defer { window.orderOut(nil) }
        window.contentView?.layoutSubtreeIfNeeded()

        let monitor = try #require(descendant(in: window.contentView) { $0 as? ReaderShortcutMonitor.MonitorView })
        try #require(monitor.handle?(.nextFeed) == true)
        window.contentView?.layoutSubtreeIfNeeded()
        try #require(monitor.handle?(.markAllRead) == true)
        #expect(library.snapshot.articles.allSatisfy { !$0.isRead })
        try await waitUntil { window.attachedSheet != nil }
        let firstAlert = try #require(window.attachedSheet)
        let cancel = try #require(alertButton(titled: "キャンセル", in: firstAlert))
        cancel.performClick(nil)
        try await waitUntil { window.attachedSheet == nil }
        #expect(library.snapshot.articles.allSatisfy { !$0.isRead })

        window.makeKeyAndOrderFront(nil)
        try clickMarkAllRead(in: window)
        #expect(library.snapshot.articles.allSatisfy { !$0.isRead })
        try await waitUntil { window.attachedSheet != nil }
        let secondAlert = try #require(window.attachedSheet)
        let confirm = try #require(alertButton(titled: "すべて既読にする", in: secondAlert))
        confirm.performClick(nil)
        try await waitUntil { window.attachedSheet == nil }
        #expect(library.snapshot.articles.filter(\.isRead).map(\.subscriptionID) == [first.id])
    }

    private func clickMarkAllRead(in window: NSWindow) throws {
        let content = try #require(window.contentView)
        // Click beside the article count below the search field in the 240 pt pane.
        let y = content.isFlipped ? 128 : content.bounds.height - 128
        let location = content.convert(NSPoint(x: 127, y: y), to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try #require(NSEvent.mouseEvent(with: type, location: location, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            window.sendEvent(event)
        }
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<80 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(25))
        }
        try #require(condition(), "The confirmation sheet did not finish presenting or dismissing.")
    }

    private func alertButton(titled title: String, in window: NSWindow) -> NSButton? {
        descendant(in: window.contentView) { view in
            guard let button = view as? NSButton, button.title == title else { return nil }
            return button
        }
    }

    private func descendant<Result>(in view: NSView?, matching: (NSView) -> Result?) -> Result? {
        guard let view else { return nil }
        if let match = matching(view) { return match }
        for subview in view.subviews {
            if let match = descendant(in: subview, matching: matching) { return match }
        }
        return nil
    }

    private struct Pane: View {
        let articles: [Article]
        let query: String
        let markAllRead: () -> Void
        @FocusState private var searchFocused: Bool

        var body: some View {
            ArticleListPane(title: "確認対象の長いフィード名", scope: .all, articles: articles, sources: [:],
                            selectedID: nil, searchRequest: 0, query: .constant(query), sortOrder: .constant(.newest),
                            searchFocused: $searchFocused, select: { _ in }, toggleRead: { _ in },
                            toggleSaved: { _ in }, requestMarkAllRead: markAllRead,
                            editCategory: { _ in }, removeFeed: { _ in })
        }
    }
}
