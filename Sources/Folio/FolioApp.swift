import FolioCore
import Observation
import SwiftUI

@main
struct FolioApp: App {
    private static let libraryDirectory = URL.applicationSupportDirectory
        .appending(path: "Folio", directoryHint: .isDirectory)

    @State private var navigation = ReaderNavigation()
    @State private var shortcuts = ReaderShortcuts()
    @State private var library = ReaderLibrary(
        fileURL: FolioApp.libraryDirectory.appending(path: "Library.json"),
        initial: DemoLibrary.make(),
        client: FeedClient(),
        articleSummaries: ArticleSummaryStore(
            directory: FolioApp.libraryDirectory.appending(path: "ArticleSummaries", directoryHint: .isDirectory),
            isAvailable: AppleArticleSummary.isAvailable,
            generate: AppleArticleSummary.generate
        )
    )

    var body: some Scene {
        Window("Folio", id: "library") {
            ReaderWindow(library: library, navigation: navigation, shortcuts: shortcuts)
                .frame(minWidth: 930, minHeight: 610)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        .defaultSize(width: 1240, height: 810)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("フィードを追加…") { navigation.dialog = .add }
                    .keyboardShortcut("n")
                Button("OPML を読み込む…") { navigation.isImportingOPML = true }
                Button("OPML に書き出す…") {
                    navigation.opmlExport = OPMLFile(data: library.exportOPML())
                    navigation.isExportingOPML = true
                }
                Button("フィードを更新") { Task { await library.refresh() } }
                    .keyboardShortcut("r")
                    .disabled(library.isRefreshing || !library.snapshot.subscriptions.contains { $0.url != nil })
                Button("記事を検索") { navigation.searchRequest += 1 }
                    .keyboardShortcut("f")
            }
        }
        Settings {
            ShortcutSettingsView(shortcuts: shortcuts)
        }
    }
}

@MainActor
@Observable
final class ReaderNavigation {
    var dialog: ReaderDialog?
    var searchRequest = 0
    var isImportingOPML = false
    var isExportingOPML = false
    var opmlExport: OPMLFile?
}

enum ReaderDialog: Identifiable {
    case add
    case category(Subscription)

    var id: String {
        switch self {
        case .add: "add"
        case .category(let source): source.id.uuidString
        }
    }
}
