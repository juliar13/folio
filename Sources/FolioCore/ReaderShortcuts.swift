import Foundation
import Observation

public enum ReaderShortcut: String, CaseIterable, Identifiable, Sendable {
    case goTo, goToday, goAll, goSaved, goIndex, organizeFeeds, openSettings
    case nextFeed, previousFeed, refresh, toggleSidebar
    case nextArticle, previousArticle, selectNextArticle, selectPreviousArticle, markAllRead
    case toggleArticle, openOriginal, toggleRead, markReadAndHide, toggleSaved, showHelp

    public var id: String { rawValue }

    public var defaultKey: String {
        switch self {
        case .goTo: "cmd+k"
        case .goToday: "g t"
        case .goAll: "g a"
        case .goSaved: "g l"
        case .goIndex: "g i"
        case .organizeFeeds: "g o"
        case .openSettings: "g p"
        case .nextFeed: "shift+j"
        case .previousFeed: "shift+k"
        case .refresh: "r"
        case .toggleSidebar: "["
        case .nextArticle: "j"
        case .previousArticle: "k"
        case .selectNextArticle: "n"
        case .selectPreviousArticle: "p"
        case .markAllRead: "shift+a"
        case .toggleArticle: "o"
        case .openOriginal: "v"
        case .toggleRead: "m"
        case .markReadAndHide: "x"
        case .toggleSaved: "s"
        case .showHelp: "?"
        }
    }
}

public enum ReaderShortcutError: Error, Equatable {
    case invalidKey
    case conflict(ReaderShortcut)
}

@MainActor
@Observable
public final class ReaderShortcuts {
    private static let preferencesKey = "ReaderShortcutOverrides"
    private let defaults: UserDefaults
    private var overrides: [String: String]

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        overrides = defaults.dictionary(forKey: Self.preferencesKey) as? [String: String] ?? [:]
    }

    public func key(for action: ReaderShortcut) -> String? {
        if let override = overrides[action.rawValue] {
            if override.isEmpty { return nil }
            if let key = Self.normalizedKey(override) { return key }
        }
        // A key customized before new defaults were added keeps its assignment.
        let key = action.defaultKey
        return overrides.values.contains { override in
            Self.normalizedKey(override).map { Self.conflicts($0, with: key) } == true
        } ? nil : key
    }

    public func action(forKey input: String) -> ReaderShortcut? {
        guard let key = Self.normalizedKey(input) else { return nil }
        return ReaderShortcut.allCases.first { self.key(for: $0) == key }
    }

    public func assign(_ input: String?, to action: ReaderShortcut) throws {
        let trimmed = input?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let key = Self.normalizedKey(trimmed)
        if !trimmed.isEmpty && key == nil { throw ReaderShortcutError.invalidKey }
        if let key, let owner = ReaderShortcut.allCases.first(where: { other in
            other != action && self.key(for: other).map { Self.conflicts($0, with: key) } == true
        }) {
            throw ReaderShortcutError.conflict(owner)
        }
        overrides[action.rawValue] = key == action.defaultKey ? nil : key ?? ""
        defaults.set(overrides, forKey: Self.preferencesKey)
    }

    public func reset() {
        overrides = [:]
        defaults.removeObject(forKey: Self.preferencesKey)
    }

    fileprivate static func normalizedKey(_ input: String) -> String? {
        if isLetterOrDigit(input) { return input.lowercased() }
        if input == "[" || input == "?" { return input }
        if input == "⌘K" || input == "⌘k" { return "cmd+k" }
        guard input.utf8.allSatisfy({ $0 < 128 }) else { return nil }
        let key = input.lowercased()
        if key == "cmd+k" { return key }
        if key.hasPrefix("shift+"), key.utf8.count == 7, let letter = key.utf8.last, (97...122).contains(letter) { return key }
        let strokes = key.split(whereSeparator: \.isWhitespace)
        if strokes.count == 2, strokes.allSatisfy({ isLetterOrDigit(String($0)) }) {
            return strokes.joined(separator: " ")
        }
        return nil
    }

    private static func isLetterOrDigit(_ input: String) -> Bool {
        guard input.utf8.count == 1, let byte = input.utf8.first else { return false }
        switch byte {
        case 48...57, 65...90, 97...122: return true
        default: return false
        }
    }

    private static func conflicts(_ first: String, with second: String) -> Bool {
        first == second || first.hasPrefix(second + " ") || second.hasPrefix(first + " ")
    }
}

public struct ReaderShortcutSequence {
    public enum Resolution: Equatable {
        case action(ReaderShortcut)
        case waiting
        case unhandled
    }

    private var pending: (key: String, deadline: TimeInterval)?

    public init() {}

    public mutating func reset() { pending = nil }

    @MainActor
    public mutating func resolve(_ input: String, at time: TimeInterval, shortcuts: ReaderShortcuts) -> Resolution {
        let previous = pending
        reset()
        guard let key = ReaderShortcuts.normalizedKey(input) else { return .unhandled }
        if let previous, time <= previous.deadline,
           let action = shortcuts.action(forKey: previous.key + " " + key) {
            return .action(action)
        }
        if let action = shortcuts.action(forKey: key) { return .action(action) }
        if ReaderShortcut.allCases.contains(where: { shortcuts.key(for: $0)?.hasPrefix(key + " ") == true }) {
            pending = (key, time + 1.2)
            return .waiting
        }
        return .unhandled
    }
}
