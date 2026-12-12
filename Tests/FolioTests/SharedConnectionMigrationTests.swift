import Foundation
import Testing
@testable import Folio

@MainActor
struct SharedConnectionMigrationTests {
    @Test func readsCurrentServerKeyOnlyForDefaultLocalAddress() throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? manager.removeItem(at: root) }
        let directory = root.appending(path: "SharedConnection")
        let server = root.appending(path: "SharedServer")
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        try manager.createDirectory(at: server, withIntermediateDirectories: true)
        let file = directory.appending(path: "settings.json")
        let current = String(repeating: "a", count: 43)
        try (current + "\n").write(to: server.appending(path: "connection-key"), atomically: true, encoding: .utf8)

        let preferences = SharedLibraryPreferences(directory: directory, readKeychain: {
            Issue.record("既存の設定ファイルからの読み込み時にキーチェーンを参照した")
            return nil
        })
        for address in ["http://localhost:8787", "http://192.168.0.2:8787", "http://127.0.0.1:8788"] {
            let settings = try JSONEncoder().encode(["address": address, "key": "previous"])
            try settings.write(to: file)
            let connection = try #require(preferences.load(legacyAddress: nil))
            #expect(connection.key == (address == "http://localhost:8787" ? current : "previous"))
            #expect(try Data(contentsOf: file) == settings)
        }
    }

    @Test func explicitSelectionOverridesOlderSettingsUntilTheNextSave() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let previous = ["address": "http://192.168.0.2:8787", "key": "previous"]
        try JSONEncoder().encode(previous).write(to: directory.appending(path: "settings.json"))
        var key = "custom"
        let preferences = SharedLibraryPreferences(directory: directory, readKeychain: { key }, saveKeychain: { key = $0 })
        let selected = "http://127.0.0.1:8787"
        let connection = try #require(preferences.load(legacyAddress: selected, legacyUseServerKey: false))
        #expect(connection.endpoint.absoluteString == selected)
        #expect(connection.key == "custom")

        let updated = try #require(URL(string: "https://192.168.1.5:8787"))
        try preferences.save(updated, key: "updated")
        let reloaded = try #require(preferences.load(legacyAddress: selected, legacyUseServerKey: false))
        #expect(reloaded.endpoint == updated)
        #expect(reloaded.key == "updated")
    }
}
