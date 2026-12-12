import FolioCore
import Foundation
import Testing
@testable import Folio

@MainActor
struct SharedLibrarySettingsTests {
    @Test func defaultServerUsesItsOwnKeyWithoutKeychainAccess() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appending(path: "SharedServer/connection-key")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let token = String(repeating: "a", count: 43)
        try (token + "\n").write(to: file, atomically: true, encoding: .utf8)
        var saved: String?
        var reads = 0
        let preferences = SharedLibraryPreferences(
            directory: root.appending(path: "SharedConnection"),
            readKeychain: { reads += 1; return saved },
            saveKeychain: { saved = $0 }
        )
        let endpoint = try #require(SharedLibraryClient.endpoint("http://localhost:8787/"))
        #expect(preferences.load(legacyAddress: endpoint.absoluteString)?.key == token)
        try preferences.save(endpoint, key: token)
        #expect(saved == nil)
        #expect(reads == 0)

        for address in ["http://192.168.0.2:8787", "http://127.0.0.1:8788", "https://127.0.0.1:8787"] {
            let other = try #require(SharedLibraryClient.endpoint(address))
            try preferences.save(other, key: "other")
            #expect(preferences.load(legacyAddress: nil)?.key == "other")
        }
        #expect(reads == 3)

        // A custom server can use the same address with a different data directory.
        try preferences.save(endpoint, key: "custom")
        #expect(preferences.load(legacyAddress: endpoint.absoluteString)?.key == "custom")
        try preferences.save(endpoint, key: token)
        #expect(preferences.load(legacyAddress: endpoint.absoluteString)?.key == token)
        #expect(saved == "custom")

        try FileManager.default.removeItem(at: file)
        #expect(preferences.load(legacyAddress: endpoint.absoluteString)?.key == nil)
        #expect(reads == 4)
    }

    @Test func labelsTheActualConnectionState() {
        #expect(SharedLibrarySettings.statusLabel(for: nil) == "未設定")
        #expect(SharedLibrarySettings.statusLabel(for: .connecting) == "接続中…")
        #expect(SharedLibrarySettings.statusLabel(for: .connected) == "接続済み")
        #expect(SharedLibrarySettings.statusLabel(for: .unavailable("接続エラー")) == "接続できません")
    }
}

@MainActor
struct SharedLibraryPreferencesTests {
    @Test func savesAndReplacesTheConnectionInAPrivateFile() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        var saved: String?
        let store = SharedLibraryPreferences(directory: directory, readKeychain: { saved }, saveKeychain: { saved = $0 })
        let original = try #require(URL(string: "http://127.0.0.1:8787"))
        let updated = try #require(URL(string: "https://192.168.1.5:8787"))

        try store.save(original, key: "original-test-key")
        #expect(SharedLibraryPreferences(directory: directory, readKeychain: { saved }).load(legacyAddress: nil)?.key == "original-test-key")

        try store.save(updated, key: "updated-test-key")
        let connection = try #require(store.load(legacyAddress: original.absoluteString))
        #expect(connection.endpoint == updated)
        #expect(connection.key == "updated-test-key")

        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        #expect(files.count == 1)
        let file = try #require(files.first)
        let contents = try String(contentsOf: file, encoding: .utf8)
        #expect(!contents.contains("updated-test-key"))
        let fileAttributes = try FileManager.default.attributesOfItem(atPath: file.path)
        let directoryAttributes = try FileManager.default.attributesOfItem(atPath: directory.path)
        #expect(fileAttributes[.posixPermissions] as? Int == 0o600)
        #expect(directoryAttributes[.posixPermissions] as? Int == 0o700)
    }

    @Test func fallsBackToTheLegacyAddressForKeyReentry() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let store = SharedLibraryPreferences(directory: directory, readKeychain: { nil })
        let connection = try #require(store.load(legacyAddress: "http://localhost:8787"))
        #expect(connection.endpoint.absoluteString == "http://127.0.0.1:8787")
        #expect(connection.key == nil)
        #expect(store.load(legacyAddress: nil) == nil)
        #expect(store.load(legacyAddress: "https://example.com") == nil)
        #expect(!FileManager.default.fileExists(atPath: directory.path))
    }
}
