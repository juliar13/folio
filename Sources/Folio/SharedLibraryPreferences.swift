import Darwin
import FolioCore
import Foundation

struct SharedLibraryPreferences {
    static let legacyAddressKey = "FolioSharedLibraryAddress"

    typealias Connection = (endpoint: URL, key: String)

    let directory: URL

    private var file: URL { directory.appending(path: "settings.json") }

    func load(legacyAddress: String?) -> Connection? {
        if let data = try? Data(contentsOf: file),
           let settings = try? JSONDecoder().decode(Settings.self, from: data),
           let endpoint = SharedLibraryClient.endpoint(settings.address), !settings.key.isEmpty {
            return (endpoint, settings.key)
        }
        return legacyAddress.flatMap(SharedLibraryClient.endpoint).map { ($0, "") }
    }

    func save(_ endpoint: URL, key: String) throws {
        let manager = FileManager.default
        let temporaryFile = directory.appending(path: UUID().uuidString)
        defer { try? manager.removeItem(at: temporaryFile) }

        try manager.createDirectory(at: directory, withIntermediateDirectories: true,
                                    attributes: [.posixPermissions: 0o700])
        let data = try JSONEncoder().encode(Settings(address: endpoint.absoluteString, key: key))
        guard manager.createFile(atPath: temporaryFile.path, contents: data, attributes: [.posixPermissions: 0o600]),
              rename(temporaryFile.path, file.path) == 0 else {
            throw CocoaError(.fileWriteUnknown)
        }
    }

    private struct Settings: Codable {
        let address: String
        let key: String
    }
}
