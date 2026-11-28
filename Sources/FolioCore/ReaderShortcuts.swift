import Foundation
import Observation

public enum ReaderShortcut: String, CaseIterable, Identifiable, Sendable {
    case nextArticle, previousArticle, openOriginal, toggleRead, toggleSaved, refresh

    public var id: String { rawValue }

    public var defaultKey: String {
        switch self {
        case .nextArticle: "j"
        case .previousArticle: "k"
        case .openOriginal: "v"
        case .toggleRead: "m"
        case .toggleSaved: "s"
        case .refresh: "r"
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
        guard let override = overrides[action.rawValue] else { return action.defaultKey }
        return override.isEmpty ? nil : Self.normalizedKey(override) ?? action.defaultKey
    }

    public func action(forKey input: String) -> ReaderShortcut? {
        guard let key = Self.normalizedKey(input) else { return nil }
        return ReaderShortcut.allCases.first { self.key(for: $0) == key }
    }

    public func assign(_ input: String?, to action: ReaderShortcut) throws {
        let trimmed = input?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let key = Self.normalizedKey(trimmed)
        if !trimmed.isEmpty && key == nil { throw ReaderShortcutError.invalidKey }
        if let key, let owner = self.action(forKey: key), owner != action {
            throw ReaderShortcutError.conflict(owner)
        }
        overrides[action.rawValue] = key == action.defaultKey ? nil : key ?? ""
        defaults.set(overrides, forKey: Self.preferencesKey)
    }

    public func reset() {
        overrides = [:]
        defaults.removeObject(forKey: Self.preferencesKey)
    }

    private static func normalizedKey(_ input: String) -> String? {
        guard input.utf8.count == 1, let byte = input.utf8.first else { return nil }
        switch byte {
        case 48...57, 65...90, 97...122: return input.lowercased()
        default: return nil
        }
    }
}
