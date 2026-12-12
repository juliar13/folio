import Foundation
import Testing
@testable import Folio

@MainActor
struct SharedLibrarySettingsTests {
    @Test func labelsTheActualConnectionState() {
        #expect(SharedLibrarySettings.statusLabel(for: nil) == "未設定")
        #expect(SharedLibrarySettings.statusLabel(for: .connecting) == "接続中…")
        #expect(SharedLibrarySettings.statusLabel(for: .connected) == "接続済み")
        #expect(SharedLibrarySettings.statusLabel(for: .unavailable("接続エラー")) == "接続できません")
    }
}

struct SharedLibraryPreferencesTests {
    @Test func savesAndReplacesTheConnectionInAPrivateFile() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = SharedLibraryPreferences(directory: directory)
        let original = try #require(URL(string: "http://127.0.0.1:8787"))
        let updated = try #require(URL(string: "https://192.168.1.5:8787"))

        try store.save(original, key: "original-test-key")
        #expect(SharedLibraryPreferences(directory: directory).load(legacyAddress: nil)?.key == "original-test-key")

        try store.save(updated, key: "updated-test-key")
        let connection = try #require(store.load(legacyAddress: original.absoluteString))
        #expect(connection.endpoint == updated)
        #expect(connection.key == "updated-test-key")

        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        #expect(files.count == 1)
        let file = try #require(files.first)
        let fileAttributes = try FileManager.default.attributesOfItem(atPath: file.path)
        let directoryAttributes = try FileManager.default.attributesOfItem(atPath: directory.path)
        #expect(fileAttributes[.posixPermissions] as? Int == 0o600)
        #expect(directoryAttributes[.posixPermissions] as? Int == 0o700)
    }

    @Test func fallsBackToTheLegacyAddressForKeyReentry() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let store = SharedLibraryPreferences(directory: directory)
        let connection = try #require(store.load(legacyAddress: "http://localhost:8787"))
        #expect(connection.endpoint.absoluteString == "http://127.0.0.1:8787")
        #expect(connection.key.isEmpty)
        #expect(store.load(legacyAddress: nil) == nil)
        #expect(store.load(legacyAddress: "https://example.com") == nil)
        #expect(!FileManager.default.fileExists(atPath: directory.path))
    }
}
