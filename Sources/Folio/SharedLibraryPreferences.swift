import Darwin
import FolioCore
import Foundation
import Security

@MainActor
struct SharedLibraryPreferences {
    static let legacyAddressKey = "FolioSharedLibraryAddress"
    static let legacySourceKey = "FolioUsesLocalServerKey"
    static let localEndpoint = URL(string: "http://127.0.0.1:8787")!

    static func webURL(for address: String) -> URL {
        SharedLibraryClient.endpoint(address) ?? localEndpoint
    }

    typealias Connection = (endpoint: URL, key: String?)

    let directory: URL
    var readKeychain: @MainActor () -> String? = SharedLibraryPreferences.readKeychainItem
    var saveKeychain: @MainActor (String) throws -> Void = SharedLibraryPreferences.saveKeychainItem

    private var file: URL { directory.appending(path: "settings.json") }
    private var localKeyFile: URL {
        directory.deletingLastPathComponent().appending(path: "SharedServer/connection-key")
    }

    func load(legacyAddress: String?, legacyUseServerKey: Bool? = nil) -> Connection? {
        if let data = try? Data(contentsOf: file),
           let settings = try? JSONDecoder().decode(Settings.self, from: data),
           let endpoint = SharedLibraryClient.endpoint(settings.address) {
            if let useServerKey = settings.useServerKey {
                return (endpoint, readKey(for: endpoint, useServerKey: useServerKey))
            }
            // Older settings.json files stored the key itself. A later explicit
            // selection in UserDefaults takes precedence over that file.
            if legacyUseServerKey == nil, let key = settings.key, !key.isEmpty {
                return (endpoint, endpoint == Self.localEndpoint ? localServerKey() ?? key : key)
            }
        }
        guard let endpoint = legacyAddress.flatMap(SharedLibraryClient.endpoint) else { return nil }
        return (endpoint, readKey(for: endpoint, useServerKey: legacyUseServerKey))
    }

    private func readKey(for endpoint: URL, useServerKey: Bool?) -> String? {
        if useServerKey == true {
            return endpoint == Self.localEndpoint ? localServerKey() : nil
        }
        if useServerKey == nil, endpoint == Self.localEndpoint, let key = localServerKey() {
            return key
        }
        return readKeychain()
    }

    func save(_ endpoint: URL, key: String) throws {
        let manager = FileManager.default
        let temporaryFile = directory.appending(path: UUID().uuidString)
        defer { try? manager.removeItem(at: temporaryFile) }

        try manager.createDirectory(at: directory, withIntermediateDirectories: true,
                                    attributes: [.posixPermissions: 0o700])
        let useServerKey = endpoint == Self.localEndpoint && key == localServerKey()
        let settings = Settings(address: endpoint.absoluteString, key: nil, useServerKey: useServerKey)
        let data = try JSONEncoder().encode(settings)
        guard manager.createFile(atPath: temporaryFile.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        if !useServerKey { try saveKeychain(key) }
        guard rename(temporaryFile.path, file.path) == 0 else {
            throw CocoaError(.fileWriteUnknown)
        }
    }

    private struct Settings: Codable {
        let address: String
        let key: String?
        let useServerKey: Bool?
    }

    private func localServerKey() -> String? {
        guard let contents = try? String(contentsOf: localKeyFile, encoding: .utf8) else { return nil }
        let key = contents.trimmingCharacters(in: .whitespacesAndNewlines)
        guard key.count >= 32, !key.contains(where: \.isNewline) else { return nil }
        return key
    }

    private static var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "dev.folio.reader.shared",
            kSecAttrAccount as String: "connection-key"
        ]
    }

    private static func readKeychainItem() -> String? {
        // The login keychain uses the file-based API. Limit UI suppression to this startup read.
        var wasAllowed = DarwinBoolean(false)
        guard SecKeychainGetUserInteractionAllowed(&wasAllowed) == errSecSuccess,
              SecKeychainSetUserInteractionAllowed(false) == errSecSuccess else { return nil }
        defer { SecKeychainSetUserInteractionAllowed(wasAllowed.boolValue) }

        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func saveKeychainItem(_ key: String) throws {
        let data = Data(key.utf8)
        let attributes = [kSecValueData as String: data]
        let update = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        let status = update == errSecItemNotFound
            ? SecItemAdd(query.merging(attributes) { _, value in value } as CFDictionary, nil)
            : update
        guard status == errSecSuccess else {
            throw SharedLibraryError.rejected("接続キーをキーチェーンに保存できませんでした。")
        }
    }
}
