import SwiftUI
import AppKit
import SwiftData

struct ContentView: View {
    let libraryContainer: ModelContainer?
    @State private var showLibrary = false
    @State private var showDiscovery = false
    @State private var showMovies = false
    @StateObject private var manager = PlatformManager()
    @State private var selectedID: UUID?
    @AppStorage("streamHubAppearance") private var appearance: Appearance = .system
    @State private var showPalette = false
    @State private var showAdd = false
    @State private var showImport = false
    @State private var importText = ""
    @State private var importError = false
    @State private var portableImport = false
    @State private var portableMessage: String?
    @State private var showPortableMessage = false
    @State private var visibility: NavigationSplitViewVisibility = .all

    private var selected: StreamingPlatform? {
        manager.platforms.first { $0.id == selectedID }
    }

    private func open(_ id: UUID) {
        showLibrary = false
        showDiscovery = false
        showMovies = false
        selectedID = id
        manager.recordOpened(id)
    }

    var body: some View {
        NavigationSplitView(columnVisibility: $visibility) {
            List(selection: $selectedID) {
                Section {
                    Button { showLibrary = false; showDiscovery = false; showMovies = false; selectedID = nil } label: {
                        Label("Home", systemImage: "house")
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("sidebar-home")
                    Button { selectedID = nil; showDiscovery = false; showMovies = false; showLibrary = true } label: {
                        Label("My Library", systemImage: "bookmark")
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("sidebar-library")
                    Button { selectedID = nil; showLibrary = false; showMovies = false; showDiscovery = true } label: {
                        Label("Discover", systemImage: "sparkles")
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("sidebar-discovery")
                    Button { selectedID = nil; showLibrary = false; showDiscovery = false; showMovies = true } label: {
                        Label("Movies", systemImage: "film")
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("sidebar-movies")
                    Button { showPalette = true } label: { Label("Search", systemImage: "magnifyingglass") }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("sidebar-search")
                }
                Section("Streaming platforms") {
                    ForEach(manager.visiblePlatforms) { platform in
                        HStack {
                            Label(platform.name.uiDisplay, systemImage: platform.icon)
                            Spacer()
                            if manager.favorites.contains(platform.id) {
                                Image(systemName: "star.fill").foregroundStyle(.secondary)
                            }
                        }
                            .tag(platform.id)
                            .accessibilityIdentifier("sidebar-platform-\(platform.id.uuidString)")
                            .contextMenu {
                                Button(manager.favorites.contains(platform.id) ? "Remove favorite" : "Add favorite") {
                                    manager.toggleFavorite(platform.id)
                                }
                                Button("Move up") { manager.move(platform.id, by: -1) }
                                Button("Move down") { manager.move(platform.id, by: 1) }
                                if platform.isCustom {
                                    Button("Remove", role: .destructive) {
                                        if selectedID == platform.id { selectedID = nil }
                                        manager.removePlatform(platform)
                                    }
                                }
                            }
                    }
                }
            }
            .safeAreaInset(edge: .top) {
                VStack(alignment: .leading, spacing: 5) {
                    Picker("Region", selection: $manager.region) {
                        Text("All regions").tag("All")
                        ForEach(manager.availableRegions, id: \.self) { code in
                            Text((Locale.current.localizedString(forRegionCode: code) ?? code).uiDisplay).tag(code)
                        }
                    }
                    .accessibilityIdentifier("region-picker")
                    Picker("Category", selection: $manager.category) {
                        Text("All categories").tag("All")
                        ForEach(Catalogue.allowedCategories.sorted(), id: \.self) { Text($0).tag($0) }
                    }
                    Toggle("Favorites only", isOn: $manager.onlyFavorites)
                        .accessibilityIdentifier("favorites-filter")
                }
                .padding(10)
            }
            .navigationSplitViewColumnWidth(min: 220, ideal: 250)
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 8) {
                HStack {
                    Button {
                        Task { await manager.refresh(force: true) }
                    } label: {
                        Label("Refresh catalogue", systemImage: "arrow.clockwise")
                    }
                    .disabled(manager.refreshing || ProcessInfo.processInfo.arguments.contains("--offline-ui-tests"))
                    .help(manager.refreshFailed ? "Refresh failed; using saved catalogue" : "Check for platform updates")
                    Spacer()
                    Menu {
                        Button("Copy custom platforms as JSON") {
                            if let json = manager.exportCustom() {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(json, forType: .string)
                            }
                        }
                        Button("Import custom platforms…") { importText = ""; importError = false; portableImport = false; showImport = true }
                        Button("Copy web-compatible custom platforms") {
                            do {
                                let json = try manager.exportPortableCustom()
                                NSPasteboard.general.clearContents()
                                guard NSPasteboard.general.setString(json, forType: .string) else {
                                    portableMessage = "Could not copy custom platforms."
                                    showPortableMessage = true
                                    return
                                }
                                portableMessage = "Portable shortcuts copied. Save the JSON privately and import it from My library on the web."
                            } catch {
                                portableMessage = error.localizedDescription + " Use the native JSON export for incompatible shortcuts."
                            }
                            showPortableMessage = true
                        }
                        Button("Import web-compatible custom platforms…") {
                            importText = ""; importError = false; portableMessage = nil; portableImport = true; showImport = true
                        }
                    } label: { Image(systemName: "ellipsis.circle") }
                }
                Text(manager.refreshFailed ? "Offline · saved catalogue" : manager.lastRefresh.map { "Updated " + $0.formatted(date: .abbreviated, time: .omitted) } ?? "Bundled catalogue")
                    .font(.caption2).foregroundStyle(.secondary)
                Button { showAdd = true } label: {
                    Label("Add platform", systemImage: "plus")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderless)
                .accessibilityIdentifier("add-platform")
                }
                .padding(12)
            }
        } detail: {
            if showMovies {
                MovieDiscoveryView(libraryContainer: libraryContainer)
            } else if showDiscovery {
                DiscoveryView(libraryContainer: libraryContainer)
            } else if showLibrary {
                if let libraryContainer {
                    PersonalLibraryView().modelContainer(libraryContainer)
                } else {
                    ContentUnavailableView("Library unavailable", systemImage: "externaldrive.badge.exclamationmark",
                                           description: Text("The local library database could not be opened. Your data has not been erased. Restart Watchvane or report the issue."))
                }
            } else if let platform = selected {
                if let url = PlatformURL.validated(platform.url) {
                    if platform.exchangeCategory != nil || (!platform.isCustom && manager.entry(for: platform.id)?.playbackMode == "browser") {
                        VStack(spacing: 14) {
                            Image(systemName: platform.icon).font(.largeTitle)
                            Text(platform.name.uiDisplay).font(.title)
                            Text("Use your supported browser for this service.").foregroundStyle(.secondary)
                            Button("Open in Browser") { NSWorkspace.shared.open(url) }
                                .accessibilityIdentifier("browser-only-open")
                        }
                    } else {
                        PlatformDetail(platform: platform, url: url)
                            .id(platform.id)
                    }
                } else {
                    ContentUnavailableView("Invalid platform URL", systemImage: "exclamationmark.shield",
                                           description: Text("Remove this custom platform and add it again using HTTPS."))
                }
            } else {
                HomeDashboard(manager: manager, onOpen: open, onSearch: { showPalette = true }, onAdd: { showAdd = true })
            }
        }
        .frame(minWidth: 900, minHeight: 600)
        .preferredColorScheme(appearance.scheme)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Picker("Appearance", selection: $appearance) {
                        ForEach(Appearance.allCases) { option in Text(option.title).tag(option) }
                    }
                } label: { Label("Appearance", systemImage: "circle.lefthalf.filled") }
                .accessibilityIdentifier("appearance-menu")
            }
        }
        .onChange(of: selectedID) { _, id in
            if let id { showLibrary = false; showDiscovery = false; showMovies = false; manager.recordOpened(id) }
        }
        .onChange(of: manager.platforms) { _, platforms in
            if let id = selectedID, !platforms.contains(where: { $0.id == id }) { selectedID = nil }
        }
        .sheet(isPresented: $showPalette) {
            PlatformPalette(manager: manager, onOpen: open)
        }
        .onReceive(NotificationCenter.default.publisher(for: .showPlatformPalette)) { _ in showPalette = true }
        .onReceive(NotificationCenter.default.publisher(for: .showHome)) { _ in showLibrary = false; showDiscovery = false; showMovies = false; selectedID = nil }
        .onReceive(NotificationCenter.default.publisher(for: .showLibrary)) { _ in selectedID = nil; showDiscovery = false; showMovies = false; showLibrary = true }
        .onReceive(NotificationCenter.default.publisher(for: .showDiscovery)) { _ in selectedID = nil; showLibrary = false; showMovies = false; showDiscovery = true }
        .sheet(isPresented: $showAdd) {
            AddPlatformView(manager: manager) { platform in
                open(platform.id)
                visibility = .all
            }
        }
        .sheet(isPresented: $showImport) {
            VStack(alignment: .leading, spacing: 12) {
                Text(portableImport ? "Import web-compatible platforms" : "Import custom platforms").font(.headline)
                Text(portableImport ? "Paste a web backup. Only portable shortcuts are imported. Existing IDs and URLs are kept; other backup data is ignored." : "Paste JSON exported from Watchvane. Existing platforms are kept.").font(.caption)
                TextEditor(text: $importText).frame(minHeight: 160).border(Color.secondary)
                if importError { Text(portableImport ? (portableMessage ?? "Invalid platform JSON. No changes were made.") : "Invalid platform JSON. No changes were made.").foregroundStyle(.red) }
                HStack {
                    Button("Cancel") { showImport = false }
                    Spacer()
                    Button("Import") {
                        do {
                            if portableImport {
                                _ = try manager.importPortableCustom(importText)
                            } else {
                                try manager.importCustom(importText)
                            }
                            importText = ""
                            showImport = false
                        } catch {
                            portableMessage = error.localizedDescription
                            importError = true
                        }
                    }
                }
            }.padding(20).frame(width: 460)
        }
        .alert("Custom platforms", isPresented: $showPortableMessage) {
            Button("OK", role: .cancel) { }
        } message: { Text(portableMessage ?? "") }
        .task {
            guard !ProcessInfo.processInfo.arguments.contains("--offline-ui-tests") else { return }
            while !Task.isCancelled {
                await manager.refresh()
                try? await Task.sleep(for: .seconds(86400))
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .showAddPlatform)) { _ in
            if NSApp.keyWindow?.isKeyWindow == true { showAdd = true }
        }
    }
}

private struct PlatformDetail: View {
    let platform: StreamingPlatform
    let url: URL
    @State private var browser = BrowserState()
    @State private var command: BrowserCommand?
    @State private var commandID = UUID()

    private func send(_ value: BrowserCommand) {
        command = value
        commandID = UUID()
    }

    private func openBrowser() {
        let destination = browser.url.flatMap { PlatformURL.validated($0.absoluteString) } ?? url
        NSWorkspace.shared.open(destination)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button { send(.back) } label: { Image(systemName: "chevron.left") }
                    .disabled(!browser.canGoBack)
                    .keyboardShortcut("[", modifiers: .command)
                    .help("Go back")
                    .accessibilityLabel("Go back")
                Button { send(.forward) } label: { Image(systemName: "chevron.right") }
                    .disabled(!browser.canGoForward)
                    .keyboardShortcut("]", modifiers: .command)
                    .help("Go forward")
                    .accessibilityLabel("Go forward")
                Button { send(.reload) } label: { Image(systemName: "arrow.clockwise") }
                    .keyboardShortcut("r", modifiers: .command)
                    .help("Reload")
                    .accessibilityLabel("Reload")
                VStack(alignment: .leading, spacing: 2) {
                    Text(platform.name.uiDisplay).font(.headline)
                    Text((browser.url?.host ?? url.host ?? "").uiDisplay)
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        .textSelection(.enabled)
                }
                Spacer()
                if browser.isLoading { ProgressView().controlSize(.small).accessibilityLabel("Loading platform") }
                Button { NSApp.keyWindow?.toggleFullScreen(nil) } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                }
                .help("Toggle window fullscreen")
                .accessibilityLabel("Toggle window fullscreen")
                Button(action: openBrowser) {
                    Label("Open in Browser", systemImage: "arrow.up.right.square")
                }
                .help("Use your default browser if playback or sign-in is unsupported")
            }
            .buttonStyle(.borderless)
            .padding(12)
            Divider()
            if browser.isLoading { ProgressView().progressViewStyle(.linear).padding(.horizontal, 12) }
            if let error = browser.error {
                HStack {
                    Label(error.uiDisplay, systemImage: "exclamationmark.triangle").font(.callout)
                    Spacer()
                    Button("Retry") { send(.reload) }
                    Button("Open in Browser", action: openBrowser)
                }
                .padding(10)
                .background(.regularMaterial)
                .accessibilityIdentifier("browser-error")
                Divider()
            }
            WebView(url: url, state: $browser, command: command, commandID: commandID)
        }
    }
}

private struct AddPlatformView: View {
    @ObservedObject var manager: PlatformManager
    let onAdd: (StreamingPlatform) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var url = ""

    private var valid: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        PlatformURL.validated(url, allowBareHost: true) != nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Add custom platform").font(.title2.bold())
            TextField("Platform name", text: $name)
                .accessibilityIdentifier("platform-name")
            TextField("HTTPS website", text: $url)
                .accessibilityIdentifier("platform-url")
            Text("Use a trusted official streaming website. HTTP and embedded credentials are not supported.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("cancel-platform")
                Button("Add") {
                    if let platform = manager.addCustomPlatform(name: name, url: url) {
                        onAdd(platform)
                        dismiss()
                    }
                }
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("save-platform")
                .disabled(!valid)
            }
        }
        .padding(24)
        .frame(width: 420)
    }
}
