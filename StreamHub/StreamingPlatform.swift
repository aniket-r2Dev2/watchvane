import Foundation
import Combine

struct StreamingPlatform: Identifiable, Codable, Hashable {
    var id = UUID()
    var name: String
    var url: String
    var icon: String
    var isCustom = false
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
        var existingURLs = Set(platforms.map(\.url))
        for item in incoming where existingURLs.insert(item.url).inserted {
            custom.append(StreamingPlatform(name: item.name, url: item.url, icon: "globe", isCustom: true))
        }
        saveCustom()
        rebuild()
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
