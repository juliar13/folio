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
