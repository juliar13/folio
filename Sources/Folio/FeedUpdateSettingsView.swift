import FolioCore
import SwiftUI

struct FeedUpdateSettingsView: View {
    let library: ReaderLibrary
    @State private var isSaving = false
    @State private var errorMessage: String?

    var body: some View {
        Form {
            Section {
                Toggle("更新された記事を新着として扱わない", isOn: Binding(
                    get: { library.snapshot.ignoreUpdatedArticles },
                    // Passing the method directly crashes Swift 6.1.2 during IR generation.
                    set: { value in save(value) }
                ))
                .disabled(isSaving || !library.canBrowse)
                .accessibilityIdentifier("feed-updates.ignore-updated-articles")
            } footer: {
                Text("有効にすると、同じ記事が再掲載されても一覧と「今日」では最初の日付を使います。タイトルや本文は更新されます。")
            }
            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.circle")
                    .foregroundStyle(.red)
            }
        }
        .formStyle(.grouped)
        .frame(width: 480, height: 175)
    }

    private func save(_ value: Bool) {
        isSaving = true
        errorMessage = nil
        Task {
            defer { isSaving = false }
            do {
                try await library.setIgnoreUpdatedArticles(value)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}
