import Foundation
import Testing
@testable import StreamHub

struct DashboardTests {
    @Test func recentPlatformsPersistDeduplicateAndClear() throws {
        let suite = "DashboardTests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let manager = PlatformManager(defaults: defaults)
        let first = try #require(manager.platforms.first)
        let second = try #require(manager.platforms.dropFirst().first)
        manager.recordOpened(first.id)
        manager.recordOpened(second.id)
        manager.recordOpened(first.id)
        manager.recordOpened(UUID())
        #expect(manager.recentPlatforms.map(\.id) == [first.id, second.id])
        let restored = PlatformManager(defaults: defaults)
        #expect(restored.recentPlatforms.map(\.id) == [first.id, second.id])
        let custom = try #require(restored.addCustomPlatform(name: "Test", url: "example.org"))
        restored.recordOpened(custom.id)
        restored.removePlatform(custom)
        #expect(!restored.recentIDs.contains(custom.id))
        restored.clearRecents()
        #expect(PlatformManager(defaults: defaults).recentPlatforms.isEmpty)
    }

    @Test func recentPlatformsAreBounded() throws {
        let suite = "DashboardTests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let manager = PlatformManager(defaults: defaults)
        for platform in manager.platforms { manager.recordOpened(platform.id) }
        #expect(manager.recentIDs.count == 8)
        #expect(manager.recentIDs.first == manager.platforms.last?.id)
    }

    @Test func paletteSearchMatchesNamesHostsCategoriesAndMultipleTerms() throws {
        let suite = "DashboardTests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let manager = PlatformManager(defaults: defaults)
        #expect(manager.search("  NETFLIX ").map(\.name) == ["Netflix"])
        #expect(manager.search("hotstar.com").map(\.name) == ["JioHotstar"])
        #expect(manager.search("sports").contains { $0.name == "JioHotstar" })
        #expect(manager.search("jio sports").map(\.name) == ["JioHotstar"])
        #expect(manager.search("nonexistent platform").isEmpty)
        #expect(manager.search(" ").count == manager.platforms.count)
        manager.onlyFavorites = true
        #expect(manager.visiblePlatforms.isEmpty)
        #expect(manager.search("Netflix").count == 1)
    }
}

struct NativePlatformPrivacyTests {
    @Test func scopedResetsPreserveUnrelatedSettings() throws {
        let suite = "NativePlatformPrivacyTests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("dark", forKey: "streamHubAppearance")
        defaults.set("keep", forKey: "unrelatedSetting")
        let preferences = try JSONEncoder().encode(DiscoveryPreferences(genres: ["Drama"]))
        defaults.set(preferences, forKey: "discoveryPreferences")
        let manager = PlatformManager(defaults: defaults)
        let custom = try #require(manager.addCustomPlatform(name: "Private", url: "example.org"))
        manager.toggleFavorite(custom.id)
        manager.recordOpened(custom.id)
        manager.region = "IN"
        manager.move(custom.id, by: -1)
        manager.clearRecents()
        #expect(manager.favorites.contains(custom.id))
        #expect(manager.platforms.contains(custom))
        #expect(defaults.data(forKey: "discoveryPreferences") == preferences)
        manager.resetPlatformCollection()
        let restored = PlatformManager(defaults: defaults)
        #expect(restored.platforms == PlatformManager.defaultPlatforms)
        #expect(restored.favorites.isEmpty && restored.order.isEmpty && restored.recentIDs.isEmpty)
        #expect(restored.region == "All")
        #expect(defaults.data(forKey: "discoveryPreferences") == preferences)
        restored.clearDiscoveryPreferences()
        #expect(defaults.data(forKey: "discoveryPreferences") == nil)
        #expect(defaults.string(forKey: "streamHubAppearance") == "dark")
        #expect(defaults.string(forKey: "unrelatedSetting") == "keep")
    }
}
