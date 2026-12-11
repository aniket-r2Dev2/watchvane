import Foundation
import Testing
@testable import StreamHub

struct StreamHubTests {
    @Test func acceptsHTTPSAndBareHost() {
        #expect(PlatformURL.validated(" https://example.com/watch ")?.host == "example.com")
        #expect(PlatformURL.validated("example.com/watch", allowBareHost: true)?.absoluteString == "https://example.com/watch")
    }

    @Test(arguments: ["http://example.com", "file:///etc/passwd", "javascript:alert(1)",
                      "https://user:password@example.com", "https://", "",
                      "https://example.com/a b", "https://example.com\\evil"])
    func rejectsUnsafeURLs(_ value: String) {
        #expect(PlatformURL.validated(value) == nil)
        #expect(PlatformURL.validated(value, allowBareHost: true) == nil)
    }

    @Test func updatedCatalogue() {
        let platforms = PlatformManager.defaultPlatforms
        #expect(platforms.contains { $0.name == "JioHotstar" })
        #expect(platforms.contains { $0.name == "YouTube" })
        #expect(!platforms.contains { $0.name == "JioCinema" || $0.name == "Disney+ Hotstar" })
        #expect(Set(platforms.map(\.id)).count == platforms.count)
        #expect(platforms.allSatisfy { PlatformURL.validated($0.url) != nil })
    }

    @Test func customPlatformsPersistAndCanBeRemoved() throws {
        let suite = "StreamHubTests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let manager = PlatformManager(defaults: defaults)
        let added = try #require(manager.addCustomPlatform(name: " Example ", url: "example.com"))
        #expect(added.name == "Example")
        #expect(manager.addCustomPlatform(name: "Unsafe", url: "http://example.com") == nil)
        #expect(manager.addCustomPlatform(name: " ", url: "https://example.com") == nil)
        let restored = PlatformManager(defaults: defaults)
        #expect(restored.platforms.contains { $0.id == added.id })
        restored.removePlatform(added)
        #expect(!PlatformManager(defaults: defaults).platforms.contains { $0.id == added.id })
        let builtIn = try #require(restored.platforms.first { !$0.isCustom })
        restored.removePlatform(builtIn)
        #expect(restored.platforms.contains(builtIn))
    }

    @Test func corruptStorageFallsBackToDefaults() throws {
        let suite = "StreamHubTests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(Data("invalid JSON".utf8), forKey: "customPlatforms")
        #expect(PlatformManager(defaults: defaults).platforms == PlatformManager.defaultPlatforms)
    }
}

struct CatalogueTests {
    private func data(revision: Int = 2, url: String = "https://www.example.org", region: String = "IN", duplicate: Bool = false) throws -> Data {
        let id = UUID(uuidString: "5a10d000-0000-4000-8000-000000000001")!
        let entry = Catalogue.Entry(id: id, name: "Example", url: url, icon: "tv", regions: [region],
                                    categories: ["Movies & TV"], pricing: "free", playbackMode: "browser")
        return try JSONEncoder().encode(Catalogue(schemaVersion: 1, revision: revision, platforms: duplicate ? [entry, entry] : [entry]))
    }

    @Test func bundledCatalogueAndStableIDs() throws {
        let bundled = try #require(Catalogue.bundled)
        #expect(bundled.platforms.count == 9)
        #expect(bundled.platforms.map(\.id) == PlatformManager.defaultPlatforms.map(\.id))
        #expect(bundled.platforms.first?.playbackMode == "browser")
    }

    @Test func rejectsUntrustedEntriesAndRollback() throws {
        for url in ["http://example.org", "https://127.0.0.1", "https://example.local", "https://user@example.org",
                    "https://example.org:8080", "https://example.org/?redirect=x"] {
            let invalid = try data(url: url)
            #expect(throws: Catalogue.Invalid.self) { try Catalogue.decode(invalid) }
        }
        let duplicated = try data(duplicate: true)
        #expect(throws: Catalogue.Invalid.self) { try Catalogue.decode(duplicated) }
        let region = try data(region: "india")
        #expect(throws: Catalogue.Invalid.self) { try Catalogue.decode(region) }
        let current = try Catalogue.decode(data(revision: 3))
        let older = try data(revision: 2)
        #expect(throws: Catalogue.Invalid.self) { try Catalogue.accepted(older, replacing: current) }
        let changed = try data(revision: 3, url: "https://other.org")
        #expect(throws: Catalogue.Invalid.self) { try Catalogue.accepted(changed, replacing: current) }
        #expect(try Catalogue.accepted(data(revision: 3), replacing: current) == current)
    }

    @MainActor @Test func refreshCacheFallbackAndPreferences() async throws {
        let suite = "CatalogueTests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let manager = PlatformManager(defaults: defaults)
        let custom = try #require(manager.addCustomPlatform(name: "Mine", url: "example.net"))
        let updated = try data()
        let date = Date(timeIntervalSince1970: 100000)
        await manager.refresh(now: date) { updated }
        #expect(manager.catalogue?.revision == 2)
        #expect(manager.platforms.contains(custom))
        let first = try #require(manager.platforms.first)
        manager.toggleFavorite(first.id)
        manager.move(first.id, by: 1)
        manager.region = "US"
        #expect(!manager.visiblePlatforms.contains(first))
        manager.region = "IN"
        #expect(manager.visiblePlatforms.contains(first))
        var requested = false
        await manager.refresh(now: date.addingTimeInterval(60)) { requested = true; return updated }
        #expect(!requested)
        await manager.refresh(force: true) { throw Catalogue.Invalid.transport }
        #expect(manager.refreshFailed)
        #expect(manager.catalogue?.revision == 2)
        let restored = PlatformManager(defaults: defaults)
        #expect(restored.catalogue?.revision == 2)
        #expect(restored.lastRefresh == date)
        #expect(restored.favorites.contains(first.id))
        #expect(restored.platforms.first == custom)
        #expect(restored.region == "IN")
    }

    @Test func customImportIsAtomicAndDoesNotTrustIDs() throws {
        let suite = "CatalogueTests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let manager = PlatformManager(defaults: defaults)
        let id = try #require(manager.platforms.first?.id)
        let item = StreamingPlatform(id: id, name: "Imported", url: "https://example.org", icon: "tv", isCustom: true)
        let text = try #require(String(data: JSONEncoder().encode([item]), encoding: .utf8))
        try manager.importCustom(text)
        try manager.importCustom(text)
        #expect(manager.platforms.filter(\.isCustom).count == 1)
        #expect(manager.platforms.last?.id != id)
        #expect(throws: (any Error).self) { try manager.importCustom("not json") }
        #expect(manager.platforms.filter(\.isCustom).count == 1)
        #expect(manager.exportCustom()?.contains("Imported") == true)
    }
}

struct CustomPlatformExchangeTests {
    @Test func webShortcutImportPreservesIDCategoryAndExistingData() throws {
        let suite = "CustomPlatformExchangeTests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let manager = PlatformManager(defaults: defaults)
        let existing = try #require(manager.addCustomPlatform(name: "Existing", url: "example.net"))
        let web = #"{"schemaVersion":1,"items":[],"events":[],"webExtension":{"schemaVersion":1,"favoritePlatformIDs":[],"customPlatforms":[{"id":"11111111-1111-4111-8111-111111111111","name":" Web stream ","url":"https://stream.example.com","category":"Sports"}]}}"#
        #expect(try manager.importPortableCustom(web) == 1)
        #expect(try manager.importPortableCustom(web) == 0)
        let restored = PlatformManager(defaults: defaults)
        #expect(restored.platforms.contains(existing))
        let row = try #require(restored.platforms.first { $0.exchangeCategory == "Sports" })
        #expect(row.id == UUID(uuidString: "11111111-1111-4111-8111-111111111111"))
        #expect(row.name == "Web stream")
        #expect(row.url == "https://stream.example.com/")
        let exported = try CustomPlatformExchange.decode(restored.exportPortableCustom())
        #expect(exported.count == 2)
        #expect(exported.contains { $0.id == row.id && $0.category == "Sports" })
        #expect(exported.contains { $0.id == existing.id && $0.category == "Movies & TV" })
        #expect(restored.exportCustom() != nil)
    }

    @Test func legacyRoundTripPreservesBrowserOnlyCategoryAndRejectsInvalidRows() throws {
        let suite = "CustomPlatformLegacyRoundTrip." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let manager = PlatformManager(defaults: defaults)
        let incoming = StreamingPlatform(name: "Portable", url: "https://stream.example.com/a$&b",
                                         icon: "globe", isCustom: true, exchangeCategory: "Sports")
        let portable = try CustomPlatformExchange.encode([incoming])
        #expect(try manager.importPortableCustom(portable) == 1)
        let legacy = try #require(manager.exportCustom())
        let secondSuite = suite + ".restore"
        let restoredDefaults = try #require(UserDefaults(suiteName: secondSuite))
        defer { restoredDefaults.removePersistentDomain(forName: secondSuite) }
        let restored = PlatformManager(defaults: restoredDefaults)
        try restored.importCustom(legacy)
        try restored.importCustom(legacy)
        let row = try #require(restored.platforms.first { $0.isCustom })
        #expect(row.exchangeCategory == "Sports")
        #expect(row.id != incoming.id)
        #expect(row.url == incoming.url)
        #expect(restored.platforms.filter(\.isCustom).count == 1)
        let invalid = StreamingPlatform(name: "Invalid", url: "https://other.example.com", icon: "globe",
                                        isCustom: true, exchangeCategory: "Unsupported")
        let valid = StreamingPlatform(name: "Other", url: "https://valid.example.com", icon: "globe", isCustom: true)
        let malformed = String(decoding: try JSONEncoder().encode([valid, invalid]), as: UTF8.self)
        #expect(throws: CustomPlatformExchange.Invalid.self) { try restored.importCustom(malformed) }
        #expect(restored.platforms.filter(\.isCustom) == [row])
        #expect(CustomPlatformExchange.canonicalURL("https://stream.example.com/a%20b") == nil)
    }

    @Test func strictPortableURLsAndAtomicInvalidImport() throws {
        let suite = "CustomPlatformExchangeInvalid." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let manager = PlatformManager(defaults: defaults)
        let original = try #require(manager.addCustomPlatform(name: "Native only", url: "https://example.org/?x=1"))
        #expect(throws: CustomPlatformExchange.Invalid.self) { try manager.exportPortableCustom() }
        for value in ["http://example.com", "https://user:pass@example.com", "https://127.0.0.1",
                      "https://example.com:8443", "https://example.com/?token=x", "https://example.com/#part",
                      "https://example.com/a/../b", "https://example.com/a%20b"] {
            #expect(CustomPlatformExchange.canonicalURL(value) == nil)
        }
        let bad = #"{"schemaVersion":1,"webExtension":{"schemaVersion":1,"customPlatforms":[{"id":"11111111-1111-4111-8111-111111111111","name":"A","url":"https://example.com/","category":"Live"},{"id":"22222222-2222-4222-8222-222222222222","name":"B","url":"https://example.com","category":"Live"}]}}"#
        #expect(throws: CustomPlatformExchange.Invalid.self) { try manager.importPortableCustom(bad) }
        #expect(PlatformManager(defaults: defaults).platforms.filter(\.isCustom) == [original])
    }
}
