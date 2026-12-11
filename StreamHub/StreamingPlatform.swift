import Foundation
import Combine

struct StreamingPlatform: Identifiable, Codable, Hashable {
    var id = UUID()
    var name: String
    var url: String
    var icon: String
    var isCustom = false
    var exchangeCategory: String? = nil
}

enum PlatformURL {
    static func validated(_ input: String, allowBareHost: Bool = false) -> URL? {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty,
              !value.contains(where: { $0.isWhitespace || $0.isNewline }),
              !value.contains("\\") else { return nil }
        let candidate = allowBareHost && !value.contains("://") ? "https://" + value : value
        guard let components = URLComponents(string: candidate),
              components.scheme?.lowercased() == "https",
              let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil,
              let url = components.url else { return nil }
        return url
    }
}

// Shared web backup envelope for portable custom shortcuts only. Legacy native
// exports remain available for entries outside the stricter web URL contract.
enum CustomPlatformExchange {
    static let maximumCount = 50
    static let maximumBytes = 8 * 1024 * 1024
    enum Invalid: LocalizedError {
        case entry, duplicate, limit, format
        var errorDescription: String? {
            switch self {
            case .entry: return "A shortcut is not web-compatible. Use a public HTTPS URL without credentials, non-default ports, queries or fragments, and a name of 1 to 80 characters."
            case .duplicate: return "The backup contains duplicate shortcut IDs or URLs."
            case .limit: return "At most 50 portable shortcuts and an 8 MiB backup are supported."
            case .format: return "Invalid or unsupported custom platform backup."
            }
        }
    }
    struct Row: Codable, Equatable {
        let id: UUID
        let name: String
        let url: String
        let category: String
    }
    private struct Extension: Codable {
        let schemaVersion: Int
        let favoritePlatformIDs: [UUID]
        let customPlatforms: [Row]
    }
    private struct ExportEnvelope: Encodable {
        let schemaVersion = 1
        let items: [LibraryBackup.Item] = []
        let events: [LibraryBackup.Event] = []
        let webExtension: Extension
    }
    private struct ImportEnvelope: Decodable {
        let schemaVersion: Int
        let webExtension: ImportExtension
        struct ImportExtension: Decodable {
            let schemaVersion: Int
            let customPlatforms: [Row]
        }
    }
    static func canonicalURL(_ raw: String) -> String? {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.utf16.count <= 2048, value.hasPrefix("https://"),
              Catalogue.validProviderURL(value),
              !value.contains("?"), !value.contains("#"),
              let url = PlatformURL.validated(value),
              var parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let host = parts.host else { return nil }
        parts.host = host.lowercased()
        if parts.port == 443 { parts.port = nil }
        if parts.percentEncodedPath.isEmpty { parts.percentEncodedPath = "/" }
        // Restrict exchange to unambiguous ASCII paths; native-only legacy
        // shortcuts with unusual encoded paths still have their original export.
        let path = parts.percentEncodedPath
        guard path.range(of: "^/[A-Za-z0-9._~!$&'()*+,;=:@/-]*$", options: .regularExpression) != nil,
              !path.split(separator: "/", omittingEmptySubsequences: false).contains(where: { $0 == "." || $0 == ".." })
        else { return nil }
        return parts.string
    }
    static func validated(_ rows: [Row]) throws -> [Row] {
        guard rows.count <= maximumCount else { throw Invalid.limit }
        var ids = Set<UUID>(), urls = Set<String>()
        return try rows.map { row in
            let name = row.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, name.utf16.count <= 80,
                  !row.name.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 }),
                  Catalogue.allowedCategories.contains(row.category),
                  let url = canonicalURL(row.url) else { throw Invalid.entry }
            guard ids.insert(row.id).inserted, urls.insert(url).inserted else { throw Invalid.duplicate }
            return Row(id: row.id, name: name, url: url, category: row.category)
        }
    }
    static func encode(_ platforms: [StreamingPlatform]) throws -> String {
        let rows = try validated(platforms.map {
            Row(id: $0.id, name: $0.name, url: $0.url, category: $0.exchangeCategory ?? "Movies & TV")
        })
        let envelope = ExportEnvelope(webExtension: Extension(schemaVersion: 1, favoritePlatformIDs: [], customPlatforms: rows))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(envelope)
        guard data.count <= maximumBytes, let text = String(data: data, encoding: .utf8) else { throw Invalid.limit }
        return text
    }
    static func decode(_ text: String) throws -> [Row] {
        guard text.utf8.count <= maximumBytes else { throw Invalid.limit }
        guard let envelope = try? JSONDecoder().decode(ImportEnvelope.self, from: Data(text.utf8)),
              envelope.schemaVersion == 1, envelope.webExtension.schemaVersion == 1 else { throw Invalid.format }
        return try validated(envelope.webExtension.customPlatforms)
    }
}

final class PlatformManager: ObservableObject {
    @Published private(set) var platforms: [StreamingPlatform] = []
    @Published private(set) var catalogue: Catalogue?
    @Published private(set) var lastRefresh: Date?
    @Published private(set) var refreshFailed = false
    @Published private(set) var refreshing = false
    @Published var region: String { didSet { defaults.set(region, forKey: "catalogueRegion") } }
    @Published var category = "All"
    @Published var onlyFavorites = false
    @Published private(set) var favorites: Set<UUID>
    @Published private(set) var order: [UUID]
    @Published private(set) var recentIDs: [UUID]
    private var custom: [StreamingPlatform]
    private let defaults: UserDefaults
    private static let storageKey = "customPlatforms"
    private static let cacheKey = "catalogueCacheV1"
    private static let dateKey = "catalogueLastRefreshV1"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let saved = defaults.data(forKey: Self.storageKey)
            .flatMap { try? JSONDecoder().decode([StreamingPlatform].self, from: $0) } ?? []
        custom = saved.filter(\.isCustom)
        region = defaults.string(forKey: "catalogueRegion") ?? "All"
        favorites = Set((defaults.stringArray(forKey: "platformFavorites") ?? []).compactMap(UUID.init(uuidString:)))
        order = (defaults.stringArray(forKey: "platformOrder") ?? []).compactMap(UUID.init(uuidString:))
        recentIDs = Array((defaults.stringArray(forKey: "recentPlatforms") ?? []).compactMap(UUID.init(uuidString:)).prefix(8))
        let bundled = Catalogue.bundled
        let cached = defaults.data(forKey: Self.cacheKey).flatMap { try? Catalogue.accepted($0, replacing: bundled) }
        catalogue = cached ?? bundled
        lastRefresh = cached == nil ? nil : defaults.object(forKey: Self.dateKey) as? Date
        rebuild()
    }

    static var defaultPlatforms: [StreamingPlatform] { Catalogue.bundled?.platforms.map(\.platform) ?? [] }

    var availableRegions: [String] {
        Array(Set(catalogue?.platforms.flatMap(\.regions).filter { $0 != "*" } ?? [])).sorted()
    }

    var recentPlatforms: [StreamingPlatform] {
        recentIDs.compactMap { id in platforms.first { $0.id == id } }
    }

    func recordOpened(_ id: UUID) {
        guard platforms.contains(where: { $0.id == id }) else { return }
        recentIDs.removeAll { $0 == id }
        recentIDs.insert(id, at: 0)
        recentIDs = Array(recentIDs.prefix(8))
        defaults.set(recentIDs.map(\.uuidString), forKey: "recentPlatforms")
    }

    func clearRecents() {
        recentIDs = []
        defaults.removeObject(forKey: "recentPlatforms")
    }

    func clearDiscoveryPreferences() {
        defaults.removeObject(forKey: "discoveryPreferences")
    }

    // Do not clear the entire defaults domain: keep the official catalogue
    // cache, appearance, discovery preferences and unrelated settings.
    func resetPlatformCollection() {
        custom = []
        favorites = []
        order = []
        recentIDs = []
        region = "All"
        category = "All"
        onlyFavorites = false
        for key in [Self.storageKey, "platformFavorites", "platformOrder", "recentPlatforms", "catalogueRegion"] {
            defaults.removeObject(forKey: key)
        }
        rebuild()
    }

    func search(_ query: String, in candidates: [StreamingPlatform]? = nil) -> [StreamingPlatform] {
        let terms = query.split(whereSeparator: \.isWhitespace).map(String.init)
        return (candidates ?? platforms).filter { platform in
            let metadata = entry(for: platform.id)
            let text = ([platform.name, PlatformURL.validated(platform.url)?.host ?? "", metadata?.pricing ?? ""] +
                        (metadata?.categories ?? [])).joined(separator: " ")
            return terms.allSatisfy { text.localizedStandardContains($0) }
        }
    }

    func entry(for id: UUID) -> Catalogue.Entry? { catalogue?.platforms.first { $0.id == id } }

    var visiblePlatforms: [StreamingPlatform] {
        platforms.filter { platform in
            if onlyFavorites && !favorites.contains(platform.id) { return false }
            guard let entry = entry(for: platform.id), !platform.isCustom else { return category == "All" }
            let matchesRegion = region == "All" || entry.regions.contains("*") || entry.regions.contains(region)
            return matchesRegion && (category == "All" || entry.categories.contains(category))
        }
    }

    @MainActor
    func refresh(force: Bool = false, now: Date = Date(),
                 fetch: () async throws -> Data = Catalogue.download) async {
        guard !refreshing else { return }
        if !force, let lastRefresh, now.timeIntervalSince(lastRefresh) >= 0,
           now.timeIntervalSince(lastRefresh) < 86400 { return }
        refreshing = true
        defer { refreshing = false }
        do {
            let data = try await fetch()
            try Task.checkCancellation()
            let next = try Catalogue.accepted(data, replacing: catalogue)
            defaults.set(data, forKey: Self.cacheKey)
            defaults.set(now, forKey: Self.dateKey)
            catalogue = next
            lastRefresh = now
            refreshFailed = false
            rebuild()
        } catch is CancellationError {
            return
        } catch {
            refreshFailed = true
        }
    }

    @discardableResult
    func addCustomPlatform(name: String, url: String) -> StreamingPlatform? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let validated = PlatformURL.validated(url, allowBareHost: true) else { return nil }
        let platform = StreamingPlatform(name: name, url: validated.absoluteString, icon: "globe", isCustom: true)
        custom.append(platform)
        saveCustom()
        rebuild()
        return platform
    }

    func removePlatform(_ platform: StreamingPlatform) {
        guard platform.isCustom else { return }
        custom.removeAll { $0.id == platform.id }
        recentIDs.removeAll { $0 == platform.id }
        defaults.set(recentIDs.map(\.uuidString), forKey: "recentPlatforms")
        favorites.remove(platform.id)
        order.removeAll { $0 == platform.id }
        saveCustom()
        savePreferences()
        rebuild()
    }

    func toggleFavorite(_ id: UUID) {
        guard platforms.contains(where: { $0.id == id }) else { return }
        if favorites.contains(id) { favorites.remove(id) } else { favorites.insert(id) }
        savePreferences()
    }

    func move(_ id: UUID, by delta: Int) {
        guard delta == -1 || delta == 1,
              let index = platforms.firstIndex(where: { $0.id == id }),
              platforms.indices.contains(index + delta) else { return }
        var ids = platforms.map(\.id)
        ids.swapAt(index, index + delta)
        order = ids
        savePreferences()
        rebuild()
    }

    func exportCustom() -> String? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(custom) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    enum ImportError: Error { case invalid }
    func importCustom(_ text: String) throws {
        let data = Data(text.utf8)
        guard data.count <= Catalogue.maximumBytes else { throw ImportError.invalid }
        let incoming = try JSONDecoder().decode([StreamingPlatform].self, from: data)
        guard incoming.count <= 100,
              incoming.allSatisfy({ $0.isCustom && !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
                    $0.name.count <= 80 && PlatformURL.validated($0.url) != nil }) else { throw ImportError.invalid }
        // Legacy exports may contain portable shortcuts. Preserve the category
        // (and therefore browser-only behavior), but never trust imported IDs.
        let normalized = try incoming.map { item -> StreamingPlatform in
            guard let category = item.exchangeCategory else { return item }
            let row = try CustomPlatformExchange.validated([
                .init(id: item.id, name: item.name, url: item.url, category: category)
            ])[0]
            return StreamingPlatform(id: row.id, name: row.name, url: row.url,
                                     icon: "globe", isCustom: true, exchangeCategory: row.category)
        }
        var existingURLs = Set(platforms.map(\.url))
        var canonicalURLs = Set(platforms.compactMap { CustomPlatformExchange.canonicalURL($0.url) })
        var next = custom
        for item in normalized {
            let canonical = CustomPlatformExchange.canonicalURL(item.url)
            guard !existingURLs.contains(item.url),
                  canonical.map({ !canonicalURLs.contains($0) }) ?? true else { continue }
            existingURLs.insert(item.url)
            if let canonical { canonicalURLs.insert(canonical) }
            next.append(StreamingPlatform(name: item.name, url: item.url, icon: "globe",
                                          isCustom: true, exchangeCategory: item.exchangeCategory))
        }
        let encoded = try JSONEncoder().encode(next)
        defaults.set(encoded, forKey: Self.storageKey)
        custom = next
        rebuild()
    }

    func exportPortableCustom() throws -> String {
        try CustomPlatformExchange.encode(custom)
    }

    @discardableResult
    func importPortableCustom(_ text: String) throws -> Int {
        let incoming = try CustomPlatformExchange.decode(text)
        // Protect all existing IDs and URLs, including the official catalogue.
        var ids = Set(platforms.map(\.id))
        var urls = Set(platforms.compactMap { CustomPlatformExchange.canonicalURL($0.url) })
        var additions: [StreamingPlatform] = []
        for row in incoming {
            guard !ids.contains(row.id), !urls.contains(row.url) else { continue }
            ids.insert(row.id)
            urls.insert(row.url)
            additions.append(StreamingPlatform(id: row.id, name: row.name, url: row.url,
                icon: "globe", isCustom: true, exchangeCategory: row.category))
        }
        guard additions.isEmpty || custom.count + additions.count <= CustomPlatformExchange.maximumCount else {
            throw CustomPlatformExchange.Invalid.limit
        }
        // Encode before mutating memory or defaults. Existing native data stays intact.
        let next = custom + additions
        let data = try JSONEncoder().encode(next)
        defaults.set(data, forKey: Self.storageKey)
        custom = next
        rebuild()
        return additions.count
    }

    private func rebuild() {
        let builtIn = catalogue?.platforms.map(\.platform) ?? []
        var seen = Set<UUID>()
        let all = (builtIn + custom).filter { seen.insert($0.id).inserted }
        let byID = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
        var emitted = Set<UUID>()
        let ordered = order.compactMap { id in emitted.insert(id).inserted ? byID[id] : nil }
        platforms = ordered + all.filter { !emitted.contains($0.id) }
    }

    private func saveCustom() {
        if let data = try? JSONEncoder().encode(custom) { defaults.set(data, forKey: Self.storageKey) }
    }

    private func savePreferences() {
        defaults.set(favorites.map(\.uuidString).sorted(), forKey: "platformFavorites")
        defaults.set(order.map(\.uuidString), forKey: "platformOrder")
    }
}
