import CryptoKit
import Foundation
import Observation

public struct ArticleSummaryRequest: Sendable {
    public let articleID: String
    public let title: String
    public let excerpt: String
    public let body: String

    init?(_ article: Article) {
        articleID = article.id
        title = String(article.entry.title.prefix(160))
        let excerptText = Self.plainText(article.entry.summary)
        let bodyText = Self.plainText(article.entry.content)
        guard !excerptText.isEmpty || !bodyText.isEmpty else { return nil }

        excerpt = !excerptText.isEmpty && !bodyText.hasPrefix(excerptText) ? String(excerptText.prefix(500)) : ""
        if bodyText.count > 1_800 {
            body = "\(bodyText.prefix(1_200))\n…\n\(bodyText.suffix(600))"
        } else {
            body = bodyText
        }
    }

    private static func plainText(_ input: String) -> String {
        ArticleBodyText.plainText(from: input).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

public enum ArticleSummaryGenerationError: Error {
    case temporarilyUnavailable
}

@MainActor
@Observable
public final class ArticleSummaryStore {
    public typealias Generate = @Sendable (ArticleSummaryRequest) async throws -> [String]

    private var summaries: [String: [String]] = [:]
    @ObservationIgnored private let engine: ArticleSummaryEngine
    @ObservationIgnored private var articles: [Article] = []
    @ObservationIgnored private var byID: [String: Article] = [:]
    @ObservationIgnored private var subscriptions: Set<UUID> = []
    @ObservationIgnored private var revision = 0
    @ObservationIgnored private(set) var worker: Task<Void, Never>?

    public init(directory: URL? = nil, isAvailable: @escaping @Sendable () -> Bool = { true },
                generate: @escaping Generate) {
        engine = ArticleSummaryEngine(directory: directory, isAvailable: isAvailable, generate: generate)
    }

    public func points(for articleID: String) -> [String]? { summaries[articleID] }

    func schedule(_ articles: [Article], subscriptions: Set<UUID>) {
        let updated = Dictionary(articles.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let valid = summaries.filter { id, _ in
            guard let previous = byID[id], let next = updated[id] else { return false }
            return Self.sameInput(previous, next)
        }
        if valid != summaries { summaries = valid }
        self.articles = articles
        byID = updated
        self.subscriptions = subscriptions
        revision &+= 1

        guard worker == nil else { return }
        worker = Task(priority: .utility) { await drain() }
    }

    private func drain() async {
        defer { worker = nil }
        while !Task.isCancelled {
            let currentRevision = revision
            let batch = await engine.prepare(articles, subscriptions: subscriptions)
            guard currentRevision == revision else { continue }
            if summaries != batch.cached { summaries = batch.cached }

            for job in batch.pending {
                guard currentRevision == revision else { break }
                do {
                    let points = try await engine.generate(job.article)
                    guard !points.isEmpty, let latest = byID[job.article.id],
                          Self.sameInput(job.article, latest) else { continue }
                    summaries[job.article.id] = points
                    await engine.save(points, for: job)
                } catch ArticleSummaryGenerationError.temporarilyUnavailable {
                    // The next startup or feed refresh can resume after a model-wide pause.
                    break
                } catch {
                    continue
                }
            }
            if currentRevision == revision { return }
        }
    }

    private static func sameInput(_ lhs: Article, _ rhs: Article) -> Bool {
        lhs.entry.title == rhs.entry.title && lhs.entry.summary == rhs.entry.summary && lhs.entry.content == rhs.entry.content
    }
}

private actor ArticleSummaryEngine {
    struct Job: Sendable {
        let article: Article
        let fingerprint: String
    }

    struct Batch: Sendable {
        var cached: [String: [String]] = [:]
        var pending: [Job] = []
    }

    private struct Record: Codable {
        let fingerprint: String
        let points: [String]
    }

    private let directory: URL?
    private let isAvailable: @Sendable () -> Bool
    private let generator: ArticleSummaryStore.Generate
    private var cache: [UUID: [String: Record]] = [:]
    private var knownSubscriptions: Set<UUID>?

    init(directory: URL?, isAvailable: @escaping @Sendable () -> Bool, generate: @escaping ArticleSummaryStore.Generate) {
        self.directory = directory
        self.isAvailable = isAvailable
        generator = generate
    }

    func prepare(_ articles: [Article], subscriptions: Set<UUID>) -> Batch {
        removeUnusedCaches(keeping: subscriptions)
        let canGenerate = isAvailable()
        var batch = Batch()
        for article in articles where subscriptions.contains(article.subscriptionID) {
            guard !article.entry.summary.isEmpty || !article.entry.content.isEmpty else { continue }
            let id = article.subscriptionID
            loadCacheIfNeeded(for: id)
            guard canGenerate || cache[id]?[article.id] != nil,
                  let data = try? JSONEncoder().encode([article.entry.title, article.entry.summary, article.entry.content]) else { continue }
            let fingerprint = "v1-\(SHA256.hash(data: data))"
            if let record = cache[id]?[article.id], record.fingerprint == fingerprint {
                batch.cached[article.id] = record.points
            } else if canGenerate {
                batch.pending.append(Job(article: article, fingerprint: fingerprint))
            }
        }
        batch.pending.sort { ReaderLibrary.newestFirst($0.article, $1.article) }
        return batch
    }

    func generate(_ article: Article) async throws -> [String] {
        guard let input = ArticleSummaryRequest(article) else { return [] }
        let points = try await generator(input)
        return Array(points.lazy.map {
            $0.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }.filter { !$0.isEmpty }.prefix(3))
    }

    func save(_ points: [String], for job: Job) {
        let id = job.article.subscriptionID
        cache[id, default: [:]][job.article.id] = Record(fingerprint: job.fingerprint, points: points)
        guard let directory, let file = file(for: id), let data = try? JSONEncoder().encode(cache[id]) else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }

    private func loadCacheIfNeeded(for id: UUID) {
        guard cache[id] == nil else { return }
        if let file = file(for: id), let data = try? Data(contentsOf: file),
           let saved = try? JSONDecoder().decode([String: Record].self, from: data) {
            cache[id] = saved
        } else {
            cache[id] = [:]
        }
    }

    private func removeUnusedCaches(keeping subscriptions: Set<UUID>) {
        guard knownSubscriptions != subscriptions else { return }
        var previous = knownSubscriptions ?? []
        if knownSubscriptions == nil, let directory,
           let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
            previous = Set(files.lazy.filter { $0.pathExtension == "json" }.compactMap {
                UUID(uuidString: $0.deletingPathExtension().lastPathComponent)
            })
        }
        for id in previous.subtracting(subscriptions) {
            cache[id] = nil
            if let file = file(for: id) { try? FileManager.default.removeItem(at: file) }
        }
        knownSubscriptions = subscriptions
    }

    private func file(for id: UUID) -> URL? { directory?.appending(path: "\(id.uuidString).json") }
}
