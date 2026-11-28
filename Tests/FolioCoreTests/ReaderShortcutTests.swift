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
