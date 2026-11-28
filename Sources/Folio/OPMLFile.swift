import SwiftUI
import UniformTypeIdentifiers

struct OPMLFile: FileDocument {
    static let contentType = UTType(importedAs: "org.opml.opml", conformingTo: .xml)
    static let readableContentTypes = [contentType]
    let data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else {
            throw CocoaError(.fileReadCorruptFile)
        }
        self.data = data
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
