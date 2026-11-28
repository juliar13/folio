import Foundation
import Testing
@testable import FolioCore

@MainActor
struct ReaderShortcutTests {
    @Test func matchesFeedlyDefaultsAndNormalizesCapsLock() throws {
        let (defaults, name) = try isolatedDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let shortcuts = ReaderShortcuts(defaults: defaults)

        #expect(shortcuts.action(forKey: "j") == .nextArticle)
        #expect(shortcuts.action(forKey: "K") == .previousArticle)
        #expect(shortcuts.action(forKey: "v") == .openOriginal)
        #expect(shortcuts.action(forKey: "m") == .toggleRead)
        #expect(shortcuts.action(forKey: "s") == .toggleSaved)
        #expect(shortcuts.action(forKey: "r") == .refresh)
        #expect(shortcuts.action(forKey: "ｊ") == nil)
    }

    @Test func resolvesFeedlyChordsAndSequences() throws {
        let (defaults, name) = try isolatedDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let shortcuts = ReaderShortcuts(defaults: defaults)
        let bindings: [String: ReaderShortcut] = [
            "cmd+k": .goTo, "g t": .goToday, "g a": .goAll, "g l": .goSaved,
            "g i": .goIndex, "g o": .organizeFeeds, "g p": .openSettings,
            "shift+j": .nextFeed, "shift+k": .previousFeed, "[": .toggleSidebar,
            "n": .selectNextArticle, "p": .selectPreviousArticle, "shift+a": .markAllRead,
            "o": .toggleArticle, "x": .markReadAndHide, "?": .showHelp
        ]
        for (key, action) in bindings {
            #expect(shortcuts.action(forKey: key) == action)
        }

        var sequence = ReaderShortcutSequence()
        func press(_ key: String, at time: TimeInterval) -> ReaderShortcutSequence.Resolution {
            sequence.resolve(key, at: time, shortcuts: shortcuts)
        }
        #expect(press("G", at: 1) == .waiting)
        #expect(press("O", at: 1.1) == .action(.organizeFeeds))
        #expect(press("g", at: 2) == .waiting)
        #expect(press("o", at: 4) == .action(.toggleArticle))
        #expect(press("g", at: 5) == .waiting)
        #expect(press("j", at: 5.1) == .action(.nextArticle))
        #expect(press("g", at: 6) == .waiting)
        sequence.reset()
        #expect(press("a", at: 6.1) == .unhandled)
    }

    @Test func keepsLegacyOverridesThatOccupyNewDefaults() throws {
        let (defaults, name) = try isolatedDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(["nextArticle": "g", "toggleRead": "n", "toggleSaved": ""],
                     forKey: "ReaderShortcutOverrides")
        let shortcuts = ReaderShortcuts(defaults: defaults)

        var sequence = ReaderShortcutSequence()
        let resolved = sequence.resolve("g", at: 1, shortcuts: shortcuts)
        #expect(resolved == .action(.nextArticle))
        #expect(shortcuts.key(for: .goAll) == nil)
        #expect(shortcuts.key(for: .goSaved) == nil)
        #expect(shortcuts.action(forKey: "n") == .toggleRead)
        #expect(shortcuts.key(for: .selectNextArticle) == nil)
        #expect(shortcuts.key(for: .toggleSaved) == nil)

        try shortcuts.assign("j", to: .nextArticle)
        try shortcuts.assign("m", to: .toggleRead)
        #expect(shortcuts.action(forKey: "g a") == .goAll)
        #expect(shortcuts.action(forKey: "n") == .selectNextArticle)
        #expect(throws: ReaderShortcutError.self) {
            try shortcuts.assign("g", to: .nextArticle)
        }
        try shortcuts.assign("Shift+U", to: .goAll)
        #expect(ReaderShortcuts(defaults: defaults).action(forKey: "shift+u") == .goAll)
        #expect(shortcuts.action(forKey: "g a") == nil)
    }

    @Test func savesAssignmentsAndDisabledKeysAndCanRestoreDefaults() throws {
        let (defaults, name) = try isolatedDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let shortcuts = ReaderShortcuts(defaults: defaults)

        try shortcuts.assign("  U ", to: .nextArticle)
        try shortcuts.assign(nil, to: .previousArticle)
        try shortcuts.assign("7", to: .toggleRead)
        let reloaded = ReaderShortcuts(defaults: defaults)

        #expect(reloaded.key(for: .nextArticle) == "u")
        #expect(reloaded.action(forKey: "J") == nil)
        #expect(reloaded.action(forKey: "u") == .nextArticle)
        #expect(reloaded.key(for: .previousArticle) == nil)
        #expect(reloaded.action(forKey: "k") == nil)
        #expect(reloaded.action(forKey: "7") == .toggleRead)
        #expect(reloaded.action(forKey: "s") == .toggleSaved)

        reloaded.reset()
        let restored = ReaderShortcuts(defaults: defaults)
        #expect(restored.action(forKey: "j") == .nextArticle)
        #expect(restored.action(forKey: "k") == .previousArticle)
        #expect(restored.action(forKey: "m") == .toggleRead)
        #expect(restored.action(forKey: "u") == nil)
    }

    @Test func rejectsConflictingAndInvalidKeysWithoutChangingAssignments() throws {
        let (defaults, name) = try isolatedDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let shortcuts = ReaderShortcuts(defaults: defaults)

        #expect(throws: ReaderShortcutError.conflict(.previousArticle)) {
            try shortcuts.assign("K", to: .nextArticle)
        }
        for key in ["jk", "あ", "K", "+"] {
            #expect(throws: ReaderShortcutError.invalidKey) {
                try shortcuts.assign(key, to: .nextArticle)
            }
        }
        #expect(shortcuts.key(for: .nextArticle) == "j")

        try shortcuts.assign("", to: .previousArticle)
        try shortcuts.assign("k", to: .nextArticle)
        #expect(shortcuts.action(forKey: "K") == .nextArticle)
        #expect(ReaderShortcuts(defaults: defaults).key(for: .previousArticle) == nil)
    }

    private func isolatedDefaults() throws -> (UserDefaults, String) {
        let name = "Folio.ReaderShortcuts.Tests.\(UUID().uuidString)"
        return (try #require(UserDefaults(suiteName: name)), name)
    }
}
