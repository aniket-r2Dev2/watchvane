import Foundation

struct DiscoveryPreferences: Codable, Equatable {
    var genres: Set<String> = []
    var languages: Set<String> = []

    static func normalized(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }

    var isEmpty: Bool { genres.isEmpty && languages.isEmpty }
}

// A preference-only backup uses the web library envelope, but contains no library
// items, history, or favorites. Import reads only the preference extension.
enum DiscoveryPreferenceExchange {
    static let maximumBytes = 8 * 1024 * 1024
    enum ExchangeError: LocalizedError {
        case invalid, tooLarge
        var errorDescription: String? {
            switch self {
            case .invalid: return "Invalid discovery preferences. Use up to 20 unique names per category, each 1 to 60 characters without commas or control characters."
            case .tooLarge: return "This backup exceeds the supported 8 MiB size."
            }
        }
    }

    private struct Choices: Codable {
        let genres: [String]
        let languages: [String]
    }

    private struct WebExtension: Codable {
        let schemaVersion: Int
        let favoritePlatformIDs: [UUID]
        let discoveryPreferences: Choices
    }

    private struct ExportEnvelope: Encodable {
        let schemaVersion = 1
        let items: [LibraryBackup.Item] = []
        let events: [LibraryBackup.Event] = []
        let webExtension: WebExtension
    }

    private struct ImportEnvelope: Decodable {
        let schemaVersion: Int
        let webExtension: ImportExtension

        struct ImportExtension: Decodable {
            let schemaVersion: Int
            let discoveryPreferences: Choices
        }
    }

    private static func canonical(_ values: [String]) throws -> [String] {
        guard values.count <= 20 else { throw ExchangeError.invalid }
        var seen = Set<String>()
        return try values.map { raw in
            let label = raw.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping
            guard !label.isEmpty, label.utf16.count <= 60, !label.contains(","),
                  !raw.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 }) else {
                throw ExchangeError.invalid
            }
            let key = label.decomposedStringWithCanonicalMapping.unicodeScalars.filter {
                switch $0.properties.generalCategory {
                case .nonspacingMark, .spacingMark, .enclosingMark: return false
                default: return true
                }
            }
            let normalized = String(String.UnicodeScalarView(key)).lowercased(with: Locale(identifier: "en_US_POSIX"))
            guard !normalized.isEmpty, seen.insert(normalized).inserted else { throw ExchangeError.invalid }
            return label
        }
    }

    static func validated(_ preferences: DiscoveryPreferences) throws -> DiscoveryPreferences {
        DiscoveryPreferences(genres: Set(try canonical(preferences.genres.sorted())),
                             languages: Set(try canonical(preferences.languages.sorted())))
    }

    static func encode(_ preferences: DiscoveryPreferences) throws -> String {
        let clean = try validated(preferences)
        let envelope = ExportEnvelope(webExtension: WebExtension(schemaVersion: 1, favoritePlatformIDs: [],
            discoveryPreferences: Choices(genres: clean.genres.sorted(), languages: clean.languages.sorted())))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(envelope)
        guard data.count <= maximumBytes, let text = String(data: data, encoding: .utf8) else { throw ExchangeError.tooLarge }
        return text
    }

    static func decode(_ text: String) throws -> DiscoveryPreferences {
        guard text.utf8.count <= maximumBytes else { throw ExchangeError.tooLarge }
        guard let envelope = try? JSONDecoder().decode(ImportEnvelope.self, from: Data(text.utf8)),
              envelope.schemaVersion == 1, envelope.webExtension.schemaVersion == 1 else { throw ExchangeError.invalid }
        let choices = envelope.webExtension.discoveryPreferences
        return DiscoveryPreferences(genres: Set(try canonical(choices.genres)), languages: Set(try canonical(choices.languages)))
    }
}

struct LocalRecommendation: Identifiable, Equatable {
    let result: DiscoveryResult
    let score: Int
    let reasons: [String]
    var id: Int { result.id }
}

enum DiscoveryRecommendations {
    // Explicit preferences only. No inferred viewing, tracking, network requests,
    // ratings masquerading as popularity or claims of streaming availability.
    static func rank(_ candidates: [DiscoveryResult], preferences: DiscoveryPreferences,
                     savedLinks: Set<String>, limit: Int = 20) -> [LocalRecommendation] {
        guard !preferences.isEmpty, limit > 0 else { return [] }
        let preferredGenres = Set(preferences.genres.map(DiscoveryPreferences.normalized).filter { !$0.isEmpty })
        let preferredLanguages = Set(preferences.languages.map(DiscoveryPreferences.normalized).filter { !$0.isEmpty })
        var seen = Set<Int>()
        let matches = candidates.enumerated().compactMap { index, result -> (Int, LocalRecommendation)? in
            let show = result.show
            guard show.isValid, !savedLinks.contains(show.sourceURL.absoluteString), seen.insert(show.id).inserted else { return nil }
            let matchedGenres = Set(show.genres.filter {
                preferredGenres.contains(DiscoveryPreferences.normalized($0))
            }).sorted()
            let matchedLanguage = show.language.flatMap { preferredLanguages.contains(DiscoveryPreferences.normalized($0)) ? $0 : nil }
            let score = matchedGenres.count * 3 + (matchedLanguage == nil ? 0 : 2)
            guard score > 0 else { return nil }
            var reasons = matchedGenres.map { "Genre: " + $0 }
            if let matchedLanguage { reasons.append("Language: " + matchedLanguage) }
            return (index, LocalRecommendation(result: result, score: score, reasons: reasons))
        }
        return Array(matches.sorted {
            if $0.1.score != $1.1.score { return $0.1.score > $1.1.score }
            return $0.0 < $1.0
        }.prefix(min(limit, 100)).map { $0.1 })
    }
}
