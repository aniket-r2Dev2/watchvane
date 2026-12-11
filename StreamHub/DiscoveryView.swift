import SwiftUI
import SwiftData
import AppKit

struct DiscoveryView: View {
    let libraryContainer: ModelContainer?
    @StateObject private var store = DiscoveryStore()
    @State private var query = ""
    @State private var genre = "All"
    @State private var language = "All"
    @State private var country = Locale.current.region?.identifier ?? "IN"
    @State private var date = Date()
    @State private var requestTask: Task<Void, Never>?
    @State private var message: String?
    @AppStorage("discoveryPreferences") private var preferenceData: Data = Data()
    @State private var showRecommendations = false
    @State private var showPreferences = false
    @State private var savedLinks: Set<String> = []
    private let countries = ["IN", "US", "GB", "CA", "AU", "DE", "FR", "JP", "KR"]
    private let offline = ProcessInfo.processInfo.arguments.contains("--offline-ui-tests")

    private var genres: [String] { Array(Set(store.results.flatMap { $0.show.genres })).sorted() }
    private var languages: [String] { Array(Set(store.results.compactMap { $0.show.language })).sorted() }
    private var filtered: [DiscoveryResult] { DiscoveryStore.filtered(store.results, genre: genre, language: language) }

    private var preferences: DiscoveryPreferences {
        (try? JSONDecoder().decode(DiscoveryPreferences.self, from: preferenceData)) ?? DiscoveryPreferences()
    }

    private var recommendations: [LocalRecommendation] {
        DiscoveryRecommendations.rank(filtered, preferences: preferences, savedLinks: savedLinks)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("DISCOVER").font(.caption.weight(.semibold)).tracking(2).foregroundStyle(.secondary)
                    Text("Find your next show.").font(.largeTitle.bold())
                    Text("TV shows and upcoming episode schedules from TVmaze.").foregroundStyle(.secondary)
                }
                Spacer()
                if store.isLoading { ProgressView().controlSize(.small) }
            }
            HStack {
                TextField("Search TV shows", text: $query)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("discovery-query")
                    .onSubmit { search() }
                Button("Search") { search() }
                    .buttonStyle(.borderedProminent)
                    .disabled(!(2...100).contains(query.trimmingCharacters(in: .whitespacesAndNewlines).count))
                    .accessibilityIdentifier("discovery-search")
            }
            HStack {
                Picker("Country", selection: $country) {
                    ForEach(countries, id: \.self) { code in
                        Text((Locale.current.localizedString(forRegionCode: code) ?? code).uiDisplay).tag(code)
                    }
                }
                DatePicker("Date", selection: $date, displayedComponents: .date)
                Button("Local schedule") {
                    load(.schedule(country: country, date: DiscoveryRequest.dateString(date)))
                }
                Button("Global web schedule") {
                    load(.globalWeb(date: DiscoveryRequest.dateString(date)))
                }
            }
            HStack {
                Picker("Genre", selection: $genre) {
                    Text("All").tag("All")
                    ForEach(genres, id: \.self) { Text($0.uiDisplay).tag($0) }
                }
                Picker("Language", selection: $language) {
                    Text("All").tag("All")
                    ForEach(languages, id: \.self) { Text($0.uiDisplay).tag($0) }
                }
                Spacer()
                if let request = store.activeRequest {
                    Button("Refresh") { load(request, force: true) }
                        .disabled(store.isLoading)
                }
            }
            HStack {
                Button("Preferences") { showPreferences = true }
                    .accessibilityIdentifier("discovery-preferences")
                Toggle("Recommended for me", isOn: $showRecommendations)
                    .toggleStyle(.checkbox)
                    .accessibilityIdentifier("discovery-recommendations")
                Spacer()
                if showRecommendations {
                    Text("Based on your preferences · current results only")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Text("Listed channels are metadata, not verified regional availability, prices or free-to-watch offers.")
                .font(.caption).foregroundStyle(.secondary)
            if let timestamp = store.fetchedAt {
                Text("Source fetched: \(timestamp.formatted(date: .abbreviated, time: .shortened))")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let error = store.error {
                Text((error + (store.fetchedAt == nil ? "" : " Showing previously fetched results.")).uiDisplay)
                    .foregroundStyle(.secondary)
            }
            if let message { Text(message.uiDisplay).font(.caption).foregroundStyle(.secondary) }
            if showRecommendations {
                if recommendations.isEmpty {
                    ContentUnavailableView("No recommendations yet", systemImage: "sparkles",
                                           description: Text("Choose preferences and search for shows or load a schedule. Already saved shows are excluded."))
                        .frame(maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 10) {
                            ForEach(recommendations) { recommendation in
                                VStack(alignment: .leading, spacing: 4) {
                                    showRow(recommendation.result)
                                    Text(recommendation.reasons.joined(separator: " · ").uiDisplay)
                                        .font(.caption).foregroundStyle(.secondary)
                                        .accessibilityIdentifier("recommendation-reasons-\(recommendation.id)")
                                }
                            }
                        }
                    }
                }
            } else if filtered.isEmpty {
                ContentUnavailableView(store.isLoading ? "Loading shows" : store.activeRequest == nil ? "Search or choose a schedule" : "No matching shows",
                                       systemImage: "sparkle.magnifyingglass",
                                       description: Text("Search by show name or browse a date. No movie catalogue or live availability guarantee."))
                    .frame(maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(filtered) { result in
                            showRow(result)
                        }
                    }
                }
            }
            HStack {
                Link("Data: TVmaze", destination: URL(string: "https://www.tvmaze.com/")!)
                Text("·")
                Link("CC BY-SA 4.0", destination: URL(string: "https://creativecommons.org/licenses/by-sa/4.0/")!)
                Spacer()
                Text("Search terms and schedule parameters go to TVmaze.").font(.caption)
            }.font(.caption).foregroundStyle(.secondary)
        }
        .padding(24)
        .onAppear {
            if !countries.contains(country) { country = "IN" }
            reloadSavedLinks()
        }
        .sheet(isPresented: $showPreferences) {
            DiscoveryPreferenceEditor(preferences: preferences,
                                      availableGenres: genres, availableLanguages: languages) { updated in
                if let data = try? JSONEncoder().encode(updated) { preferenceData = data }
            }
        }
        .onDisappear { requestTask?.cancel(); store.cancel() }
    }

    private func showRow(_ result: DiscoveryResult) -> some View {
        let show = result.show
        return HStack(alignment: .top, spacing: 12) {
            Image(systemName: "tv")
                .font(.title2).foregroundStyle(Color.accentColor)
                .frame(width: 48, height: 48)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 4) {
                Text(show.name.uiDisplay).font(.headline)
                    .accessibilityIdentifier("discovery-title-\(show.id)")
                Text(([show.language].compactMap { $0 } + show.genres).joined(separator: " · ").uiDisplay)
                    .font(.caption).foregroundStyle(.secondary)
                Text(("Listed channel: " + show.channel + (show.channelRegion.map { " (\($0))" } ?? "")).uiDisplay)
                    .font(.caption).foregroundStyle(.secondary)
                if let date = result.airDate { Text(("Listed air date: " + date).uiDisplay).font(.caption) }
                if let rating = show.rating?.average, (0...10).contains(rating) {
                    Text("TVmaze rating: " + rating.formatted(.number.precision(.fractionLength(1))) + "/10")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Link("TVmaze details", destination: show.sourceURL)
            Button(savedLinks.contains(show.sourceURL.absoluteString) ? "Saved" : "Save to library") { save(show) }
                .disabled(libraryContainer == nil || savedLinks.contains(show.sourceURL.absoluteString))
                .accessibilityIdentifier("discovery-save-\(show.id)")
        }
        .padding(12)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 12))
    }

    private func search() {
        load(.search(query.trimmingCharacters(in: .whitespacesAndNewlines)))
    }

    private func load(_ request: DiscoveryRequest, force: Bool = false) {
        requestTask?.cancel()
        genre = "All"
        language = "All"
        message = nil
        requestTask = Task {
            if offline {
                await store.load(request, force: force) { request in
                    let data = Data("""
                    [{"show":{"id":990001,"name":"CI Discovery Show","language":"English","genres":["Drama"],"premiered":"2025-01-01","rating":{"average":8.0},"network":null,"webChannel":null}}]
                    """.utf8)
                    if case .search = request { return try DiscoveryClient.decode(data, request: request) }
                    return []
                }
            } else {
                await store.load(request, force: force)
            }
        }
    }

    private func reloadSavedLinks() {
        guard let context = libraryContainer?.mainContext else { return }
        do {
            let items = try context.fetch(FetchDescriptor<LibraryItem>())
            savedLinks = Set(items.compactMap(\.link))
        } catch {
            message = "Could not load saved titles."
        }
    }

    private func save(_ show: DiscoveryShow) {
        guard let context = libraryContainer?.mainContext else { return }
        do {
            let added = try DiscoveryLibrary.save(show, in: context)
            reloadSavedLinks()
            message = added ? "Saved to My Library with TVmaze source link." : "Already in My Library."
        } catch {
            message = error.localizedDescription
        }
    }
}

private struct DiscoveryPreferenceEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var preferences: DiscoveryPreferences
    let availableGenres: [String]
    let availableLanguages: [String]
    let onSave: (DiscoveryPreferences) -> Void
    @State private var exchangeMessage: String?
    @State private var exchangeError = false

    private var genreOptions: [String] {
        Array(Set(["Drama", "Comedy", "Action", "Crime", "Science-Fiction", "Thriller", "Romance", "Fantasy", "Documentary"] + availableGenres).union(preferences.genres)).sorted()
    }

    private var languageOptions: [String] {
        Array(Set(["English", "Hindi", "Tamil", "Telugu", "Kannada", "Malayalam", "Korean", "Japanese"] + availableLanguages).union(preferences.languages)).sorted()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Discovery preferences").font(.title2.bold())
            Text("These choices stay on your Mac. They rank only the shows in your current results.").font(.caption)
                .foregroundStyle(.secondary)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Genres").font(.headline)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), alignment: .leading)], alignment: .leading) {
                        ForEach(genreOptions, id: \.self) { option in
                            Toggle(option.uiDisplay, isOn: Binding(
                                get: { preferences.genres.contains(option) },
                                set: { if $0 { preferences.genres.insert(option) } else { preferences.genres.remove(option) } }
                            )).toggleStyle(.checkbox)
                            .accessibilityIdentifier("preference-genre-\(option)")
                        }
                    }
                    Text("Languages").font(.headline)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), alignment: .leading)], alignment: .leading) {
                        ForEach(languageOptions, id: \.self) { option in
                            Toggle(option.uiDisplay, isOn: Binding(
                                get: { preferences.languages.contains(option) },
                                set: { if $0 { preferences.languages.insert(option) } else { preferences.languages.remove(option) } }
                            )).toggleStyle(.checkbox)
                            .accessibilityIdentifier("preference-language-\(option)")
                        }
                    }
                }
            }
            HStack {
                Button("Copy preferences as JSON") {
                    do {
                        let text = try DiscoveryPreferenceExchange.encode(preferences)
                        NSPasteboard.general.clearContents()
                        guard NSPasteboard.general.setString(text, forType: .string) else {
                            exchangeError = true
                            exchangeMessage = "Could not copy preferences."
                            return
                        }
                        exchangeError = false
                        exchangeMessage = "Preferences copied. Keep the JSON somewhere private."
                    } catch {
                        exchangeError = true
                        exchangeMessage = error.localizedDescription
                    }
                }
                Button("Paste preferences from JSON") {
                    do {
                        guard let text = NSPasteboard.general.string(forType: .string) else {
                            throw DiscoveryPreferenceExchange.ExchangeError.invalid
                        }
                        let imported = try DiscoveryPreferenceExchange.decode(text)
                        preferences = imported
                        exchangeError = false
                        exchangeMessage = "Preferences loaded into this editor. Save to replace your current choices, or cancel."
                    } catch {
                        exchangeError = true
                        exchangeMessage = error.localizedDescription
                    }
                }
            }
            if let exchangeMessage {
                Text(exchangeMessage).font(.caption).foregroundStyle(exchangeError ? Color.red : Color.secondary)
            }
            HStack {
                Button("Reset") { preferences = DiscoveryPreferences(); exchangeMessage = nil }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save preferences") {
                    do {
                        let clean = try DiscoveryPreferenceExchange.validated(preferences)
                        onSave(clean)
                        dismiss()
                    } catch {
                        exchangeError = true
                        exchangeMessage = error.localizedDescription
                    }
                }
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("preference-save")
            }
        }
        .padding(22).frame(width: 550, height: 470)
    }
}
