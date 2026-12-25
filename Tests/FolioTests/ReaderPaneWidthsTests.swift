import AppKit
import FolioCore
import SwiftUI
import Testing
@testable import Folio

@Suite(.serialized, .timeLimit(.minutes(1)))
struct ReaderPaneWidthsTests {
    @Test func theSidebarDividerResizesItsAdjacentPanes() {
        let initial = ReaderPaneWidths(windowWidth: 1240, showsSidebar: true)
        let wider = initial.resized(.sidebar, by: 40)
        let narrower = initial.resized(.sidebar, by: -40)

        #expect(abs(wider.sidebar - initial.sidebar - 40) < 0.01)
        #expect(abs(wider.list - initial.list + 40) < 0.01)
        #expect(abs(narrower.sidebar - initial.sidebar + 40) < 0.01)
        #expect(abs(narrower.list - initial.list - 40) < 0.01)
        #expect(abs(wider.reader - initial.reader) < 0.01)
        #expect(abs(narrower.reader - initial.reader) < 0.01)
    }

    @Test func theListDividerResizesItsAdjacentPanesWithOrWithoutTheSidebar() {
        for showsSidebar in [true, false] {
            let initial = ReaderPaneWidths(windowWidth: 1240, showsSidebar: showsSidebar)
            let wider = initial.resized(.list, by: 50)
            let narrower = initial.resized(.list, by: -50)

            #expect(initial.sidebar == (showsSidebar ? 217 : 0))
            #expect(wider.sidebar == initial.sidebar)
            #expect(abs(wider.list - initial.list - 50) < 0.01)
            #expect(abs(wider.reader - initial.reader + 50) < 0.01)
            #expect(abs(narrower.list - initial.list + 50) < 0.01)
            #expect(abs(narrower.reader - initial.reader - 50) < 0.01)
        }
    }

    @Test func draggingAndWindowResizingKeepAllVisiblePanesUsable() {
        let initial = ReaderPaneWidths(windowWidth: 930, showsSidebar: true)
        #expect(initial.resized(.sidebar, by: -1000).sidebar == 160)
        #expect(initial.resized(.sidebar, by: 1000).list == 240)
        #expect(initial.resized(.list, by: -1000).list == 240)
        #expect(initial.resized(.list, by: 1000).reader == 360)

        let narrow = ReaderPaneWidths(windowWidth: 930, showsSidebar: true, preferredSidebar: 300, preferredList: 630)
        #expect(narrow.list >= 240)
        #expect(narrow.reader >= 360)

        let hidden = ReaderPaneWidths(windowWidth: 930, showsSidebar: false, preferredSidebar: 300, preferredList: 630)
        #expect(hidden.sidebar == 0)
        #expect(hidden.reader >= 360)
        #expect(hidden.list > narrow.list)

        let restored = ReaderPaneWidths(windowWidth: 1400, showsSidebar: true, preferredSidebar: 300, preferredList: 630)
        #expect(restored.sidebar == 300)
        #expect(restored.list == 630)
    }

    @MainActor
    @Test func draggingBothDividersInAReaderWindowSavesWidthsForTheNextWindow() async throws {
        let suite = "FolioPaneWidthsTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let sidebarKey = "ReaderSidebarWidth"
        let listKey = "ReaderArticleListWidth"
        let dividerWidth = ReaderPaneDivider.width
        let initial = ReaderPaneWidths(windowWidth: 1240, showsSidebar: true)
        let sidebarDividerX = initial.sidebar + dividerWidth / 2
        let listDividerX = initial.sidebar + initial.list + 1.5 * dividerWidth

        let firstWindow = makeWindow(defaults: defaults)
        defer { firstWindow.orderOut(nil) }
        try await drag(in: firstWindow, from: sidebarDividerX + 2, by: 40)
        #expect(abs(defaults.double(forKey: sidebarKey) - Double(initial.sidebar) - 40) < 0.01)
        #expect(abs(defaults.double(forKey: listKey) - Double(initial.list) + 40) < 0.01)
        try await drag(in: firstWindow, from: listDividerX, by: 70)
        #expect(abs(defaults.double(forKey: listKey) - Double(initial.list) - 30) < 0.01)
        firstWindow.orderOut(nil)

        let reopenedWindow = makeWindow(defaults: defaults)
        defer { reopenedWindow.orderOut(nil) }
        try await drag(in: reopenedWindow, from: sidebarDividerX + 40, by: -20)
        #expect(abs(defaults.double(forKey: sidebarKey) - Double(initial.sidebar) - 20) < 0.01)
        #expect(abs(defaults.double(forKey: listKey) - Double(initial.list) - 50) < 0.01)
        reopenedWindow.orderOut(nil)

        let windowWithoutSidebar = makeWindow(defaults: defaults, showsSidebar: false)
        defer { windowWithoutSidebar.orderOut(nil) }
        try await drag(in: windowWithoutSidebar, from: initial.list + 50 + dividerWidth / 2, by: -30)
        #expect(abs(defaults.double(forKey: sidebarKey) - Double(initial.sidebar) - 20) < 0.01)
        #expect(abs(defaults.double(forKey: listKey) - Double(initial.list) - 20) < 0.01)
    }

    @MainActor
    private func makeWindow(defaults: UserDefaults, showsSidebar: Bool = true) -> NSWindow {
        _ = NSApplication.shared
        let reader = ReaderWindow(library: ReaderLibrary(initial: .init(), client: FeedClient()),
                                  navigation: ReaderNavigation(), shortcuts: ReaderShortcuts(),
                                  showsSidebar: .constant(showsSidebar))
            .defaultAppStorage(defaults)
        let bounds = NSRect(x: 0, y: 0, width: 1240, height: 810)
        let window = NSWindow(contentRect: bounds, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView: reader)
        window.makeKeyAndOrderFront(nil)
        window.contentView?.layoutSubtreeIfNeeded()
        return window
    }

    @MainActor
    private func drag(in window: NSWindow, from x: CGFloat, by translation: CGFloat) async throws {
        let content = try #require(window.contentView)
        let handle = try #require(content.hitTest(NSPoint(x: x, y: 400)))
        let originalX = handle.convert(.zero, to: nil).x
        for (type, offset) in [(NSEvent.EventType.leftMouseDown, 0), (.leftMouseDragged, translation), (.leftMouseUp, translation)] {
            let event = try #require(NSEvent.mouseEvent(with: type, location: NSPoint(x: x + offset, y: 400),
                modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            window.sendEvent(event)
            try await Task.sleep(for: .milliseconds(30))
            content.layoutSubtreeIfNeeded()
            if type == .leftMouseDragged {
                #expect(abs(handle.convert(.zero, to: nil).x - originalX - translation) < 1)
            }
        }
    }
}
