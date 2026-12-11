import Foundation
import Testing
@testable import StreamHub

struct RecommendationTests {
    private func candidate(_ id: Int, _ genres: [String], _ language: String?) -> DiscoveryResult {
        DiscoveryResult(show: DiscoveryShow(id: id, name: "Show \(id)", language: language,
                                            genres: genres, premiered: nil, rating: nil, network: nil, webChannel: nil))
    }

    @Test func ranksExplicitMatchesAndExcludesSaved() {
        let a = candidate(1, ["Drama"], "English")
        let b = candidate(2, ["Drama", "Comedy"], "English")
        let c = candidate(3, ["Crime"], "English")
        let d = candidate(4, ["Horror"], "French")
        let preferences = DiscoveryPreferences(genres: ["drama", "COMEDY"], languages: ["english"])
        let ranked = DiscoveryRecommendations.rank([a,b,c,d,b], preferences: preferences, savedLinks: [a.show.sourceURL.absoluteString])
        #expect(ranked.map(\.id) == [2,3])
        #expect(ranked.first?.score == 8)
        #expect(ranked.first?.reasons == ["Genre: Comedy", "Genre: Drama", "Language: English"])
    }

    @Test func noPreferencesNoGuessAndStableTies() {
        let a = candidate(1, ["Drama"], nil)
        let b = candidate(2, ["Drama"], nil)
        #expect(DiscoveryRecommendations.rank([a,b], preferences: .init(), savedLinks: []).isEmpty)
        let preferences = DiscoveryPreferences(genres: ["Drama"])
        #expect(DiscoveryRecommendations.rank([b,a], preferences: preferences, savedLinks: []).map(\.id) == [2,1])
        #expect(DiscoveryRecommendations.rank([a,b], preferences: preferences, savedLinks: [], limit: 1).map(\.id) == [1])
        #expect(DiscoveryRecommendations.rank([a,b], preferences: preferences, savedLinks: [], limit: 0).isEmpty)
    }

    @Test func preferenceExchangeRoundTripUsesWebEnvelope() throws {
        let preferences = DiscoveryPreferences(genres: ["Drama", "Comedy"], languages: ["Español"])
        let text = try DiscoveryPreferenceExchange.encode(preferences)
        #expect(try DiscoveryPreferenceExchange.decode(text) == preferences)
        let raw = try #require(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        #expect(raw["schemaVersion"] as? Int == 1)
        #expect((raw["items"] as? [Any])?.isEmpty == true)
        #expect((raw["events"] as? [Any])?.isEmpty == true)
        let extensionValue = try #require(raw["webExtension"] as? [String: Any])
        #expect((extensionValue["favoritePlatformIDs"] as? [Any])?.isEmpty == true)
        #expect(try DiscoveryPreferenceExchange.decode(DiscoveryPreferenceExchange.encode(.init())).isEmpty)
    }

    @Test func preferenceExchangeReadsWebBackupAndRejectsMalformedInput() throws {
        let web = #"{"schemaVersion":1,"items":[],"events":[],"webExtension":{"schemaVersion":1,"favoritePlatformIDs":[],"discoveryPreferences":{"genres":["Drama","Comedy"],"languages":["Español"]}}}"#
        #expect(try DiscoveryPreferenceExchange.decode(web) == DiscoveryPreferences(genres: ["Drama", "Comedy"], languages: ["Español"]))
        for invalid in [
            web.replacingOccurrences(of: "\"Comedy\"", with: "\" drama \""),
            web.replacingOccurrences(of: "\"Comedy\"", with: "\"Drama\""),
            web.replacingOccurrences(of: "\"Comedy\"", with: "\"a,b\""),
            web.replacingOccurrences(of: "\"Comedy\"", with: "\"a\\nb\""),
            web.replacingOccurrences(of: "\"Español\"", with: "\"\(String(repeating: "x", count: 61))\""),
            web.replacingOccurrences(of: "\"schemaVersion\":1", with: "\"schemaVersion\":2"),
            #"{"schemaVersion":1,"items":[],"events":[]}"#,
            "not JSON"
        ] {
            #expect(throws: DiscoveryPreferenceExchange.ExchangeError.self) {
                try DiscoveryPreferenceExchange.decode(invalid)
            }
        }
        #expect(throws: DiscoveryPreferenceExchange.ExchangeError.self) {
            try DiscoveryPreferenceExchange.decode(String(repeating: " ", count: DiscoveryPreferenceExchange.maximumBytes + 1))
        }
        #expect(throws: DiscoveryPreferenceExchange.ExchangeError.self) {
            try DiscoveryPreferenceExchange.validated(.init(genres: Set((0..<21).map { "Genre \($0)" })))
        }
    }

    @Test func preferencesRoundTripAndDiacritics() throws {
        let preferences = DiscoveryPreferences(genres: ["Drama"], languages: ["Español"])
        let decoded = try JSONDecoder().decode(DiscoveryPreferences.self, from: JSONEncoder().encode(preferences))
        #expect(decoded == preferences)
        let result = candidate(1, [], "Espanol")
        #expect(DiscoveryRecommendations.rank([result], preferences: decoded, savedLinks: []).map(\.id) == [1])
    }
}
