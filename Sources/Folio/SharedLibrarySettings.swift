import FolioCore
import Security
import SwiftUI

enum SharedLibraryPreferences {
    static let addressKey = "FolioSharedLibraryAddress"

    private static var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "dev.folio.reader.shared",
            kSecAttrAccount as String: "connection-key"
        ]
    }

    static func readKey() -> String? {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func saveKey(_ key: String) throws {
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

struct SharedLibrarySettings: View {
    let library: ReaderLibrary
    let currentAddress: String
    let connect: (URL, String) throws -> Void
    @State private var address = ""
    @State private var token = ""
    @State private var message: String?

    var body: some View {
        Form {
            Section("共通サーバー") {
                LabeledContent("接続状況") {
                    Text(Self.statusLabel(for: library.sharedConnection))
                        .accessibilityIdentifier("shared-server-status")
                }
                if case .unavailable(let reason) = library.sharedConnection {
                    Text(reason).foregroundStyle(.secondary)
                }
                TextField("サーバーのアドレス", text: $address, prompt: Text("http://127.0.0.1:8787"))
                    .accessibilityIdentifier("shared-server-address")
                SecureField("接続キー", text: $token)
                    .accessibilityIdentifier("shared-server-key")
                Button("共通サーバーに接続", action: save)
                    .disabled(address.isEmpty || token.isEmpty)
                if let message {
                    Text(message).foregroundStyle(.secondary)
                }
            }
            Section {
                Text("共通サーバーを使うと、Web 版と記事の状態を共有します。切り替える前に、これまでの購読はファイルメニューから OPML に書き出せます。")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 480, height: 520)
        .onAppear { address = currentAddress }
        .task(id: ObjectIdentifier(library)) { await library.syncSharedLibrary() }
    }

    static func statusLabel(for connection: SharedConnection?) -> String {
        switch connection {
        case nil: "未設定"
        case .connecting: "接続中…"
        case .connected: "接続済み"
        case .unavailable: "接続できません"
        }
    }

    private func save() {
        guard let url = SharedLibraryClient.endpoint(address) else {
            message = "自宅 LAN 内の IPv4 アドレスとポートを入力してください。"
            return
        }
        let key = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        do {
            try connect(url, key)
            token = ""
            message = nil
        } catch {
            message = error.localizedDescription
        }
    }
}
