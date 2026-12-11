import Foundation
import SwiftData

enum LibraryKind: String, Codable, CaseIterable, Identifiable {
    case movie, show, bookmark
    var id: String { rawValue }
    var title: String {
        switch self {
        case .movie: return "Movie"
        case .show: return "TV show"
        case .bookmark: return "Bookmark"
        }
    }
    var icon: String {
        switch self {
        case .movie: return "film"
        case .show: return "tv"
        case .bookmark: return "bookmark"
        }
    }
}

enum LibraryAction: String, Codable {
    case markedWatched, markedUnwatched, openedLink
    var title: String {
        switch self {
        case .markedWatched: return "Marked watched"
        case .markedUnwatched: return "Marked unwatched"
        case .openedLink: return "Requested browser open"
        }
    }
}

@Model final class LibraryItem {
    @Attribute(.unique) var id: UUID
    var title: String
    var kind: String
    var link: String?
    var createdAt: Date
    var watchedAt: Date?

    init(id: UUID = UUID(), title: String, kind: LibraryKind, link: String?,
         createdAt: Date = Date(), watchedAt: Date? = nil) {
        self.id = id
        self.title = title
        self.kind = kind.rawValue
        self.link = link
        self.createdAt = createdAt
        self.watchedAt = watchedAt
    }

    var type: LibraryKind { LibraryKind(rawValue: kind) ?? .bookmark }
}

@Model final class LibraryEvent {
    @Attribute(.unique) var id: UUID
    var itemID: UUID
    var action: String
    var date: Date

    init(id: UUID = UUID(), itemID: UUID, action: LibraryAction, date: Date = Date()) {
        self.id = id
        self.itemID = itemID
        self.action = action.rawValue
        self.date = date
    }

    var label: String { LibraryAction(rawValue: action)?.title ?? "Activity" }
}

enum LibrarySchema: VersionedSchema {
    static var versionIdentifier = Schema.Version(1, 0, 0)
    static var models: [any PersistentModel.Type] { [LibraryItem.self, LibraryEvent.self] }
}

enum LibraryMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [LibrarySchema.self] }
    static var stages: [MigrationStage] { [] }
}

enum LibraryPersistence {
    static func makeContainer(inMemory: Bool = false, name: String = "PersonalLibrary") throws -> ModelContainer {
        let schema = Schema(versionedSchema: LibrarySchema.self)
        let configuration = ModelConfiguration(name, schema: schema,
                                               isStoredInMemoryOnly: inMemory,
                                               cloudKitDatabase: .none)
        return try ModelContainer(for: schema, migrationPlan: LibraryMigrationPlan.self,
                                  configurations: [configuration])
    }
}

struct LibraryBackup: Codable {
    let schemaVersion: Int
    let items: [Item]
    let events: [Event]

    struct Item: Codable {
        let id: UUID
        let title: String
        let kind: LibraryKind
        let link: String?
        let createdAt: Date
        let watchedAt: Date?
    }

    struct Event: Codable {
        let id: UUID
        let itemID: UUID
        let action: LibraryAction
        let date: Date
    }
}

struct LibraryStatistics: Equatable {
    let watchlist: Int
    let watched: Int
    let bookmarks: Int

    init(items: [LibraryItem]) {
        watchlist = items.filter { $0.type != .bookmark && $0.watchedAt == nil }.count
        watched = items.filter { $0.type != .bookmark && $0.watchedAt != nil }.count
        bookmarks = items.filter { $0.type == .bookmark }.count
    }
}

enum LibraryError: LocalizedError {
    case invalidTitle, invalidLink, invalidStatus, invalidBackup, tooLarge
    var errorDescription: String? {
        switch self {
        case .invalidTitle: return "Enter a title between 1 and 200 characters."
        case .invalidLink: return "Use a valid HTTPS link without embedded credentials. Bookmarks require a link."
        case .invalidStatus: return "Bookmarks do not have a watched status."
        case .invalidBackup: return "This backup is invalid or uses an unsupported format."
        case .tooLarge: return "This backup exceeds the supported size."
        }
    }
}

@MainActor enum LibraryRepository {
    static let maximumBackupBytes = 8 * 1024 * 1024

    static func validate(title: String, kind: LibraryKind, link: String?) throws -> (String, String?) {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty, cleanTitle.count <= 200,
              !cleanTitle.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else {
            throw LibraryError.invalidTitle
        }
        let text = link?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !text.isEmpty else {
            if kind == .bookmark { throw LibraryError.invalidLink }
            return (cleanTitle, nil)
        }
        guard text.utf8.count <= 4096, let url = PlatformURL.validated(text),
              url.host != nil else { throw LibraryError.invalidLink }
        return (cleanTitle, url.absoluteString)
    }

    @discardableResult
    static func add(title: String, kind: LibraryKind, link: String?, in context: ModelContext) throws -> LibraryItem {
        let (title, link) = try validate(title: title, kind: kind, link: link)
        let item = LibraryItem(title: title, kind: kind, link: link)
        context.insert(item)
        try save(context)
        return item
    }

    static func edit(_ item: LibraryItem, title: String, link: String?, in context: ModelContext) throws {
        let (title, link) = try validate(title: title, kind: item.type, link: link)
        item.title = title
        item.link = link
        try save(context)
    }

    static func toggleWatched(_ item: LibraryItem, in context: ModelContext, now: Date = Date()) throws {
        guard item.type != .bookmark else { throw LibraryError.invalidStatus }
        let watched = item.watchedAt == nil
        item.watchedAt = watched ? now : nil
        context.insert(LibraryEvent(itemID: item.id, action: watched ? .markedWatched : .markedUnwatched, date: now))
        try save(context)
    }

    // A browser-open request is not evidence of playback or completion.
    static func recordLinkRequest(_ item: LibraryItem, in context: ModelContext, now: Date = Date()) throws {
        guard let link = item.link, PlatformURL.validated(link) != nil else { throw LibraryError.invalidLink }
        context.insert(LibraryEvent(itemID: item.id, action: .openedLink, date: now))
        try save(context)
    }

    static func remove(_ item: LibraryItem, in context: ModelContext) throws {
        let id = item.id
        let events = try context.fetch(FetchDescriptor<LibraryEvent>(predicate: #Predicate { $0.itemID == id }))
        for event in events { context.delete(event) }
        context.delete(item)
        try save(context)
    }

    static func clearHistory(in context: ModelContext) throws {
        for event in try context.fetch(FetchDescriptor<LibraryEvent>()) { context.delete(event) }
        try save(context)
    }

    // Fetch both collections before mutating, then save once. On a failed
    // save the existing rollback path restores both collections.
    static func clearAll(in context: ModelContext) throws {
        let items = try context.fetch(FetchDescriptor<LibraryItem>())
        let events = try context.fetch(FetchDescriptor<LibraryEvent>())
        for event in events { context.delete(event) }
        for item in items { context.delete(item) }
        try save(context)
    }

    static func export(in context: ModelContext) throws -> String {
        let items = try context.fetch(FetchDescriptor<LibraryItem>(sortBy: [SortDescriptor(\.createdAt)]))
        let events = try context.fetch(FetchDescriptor<LibraryEvent>(sortBy: [SortDescriptor(\.date)]))
        let backup = LibraryBackup(schemaVersion: 1, items: try items.map { item in
            guard let kind = LibraryKind(rawValue: item.kind) else { throw LibraryError.invalidBackup }
            return .init(id: item.id, title: item.title, kind: kind, link: item.link,
                         createdAt: item.createdAt, watchedAt: item.watchedAt)
        }, events: try events.map { event in
            guard let action = LibraryAction(rawValue: event.action) else { throw LibraryError.invalidBackup }
            return .init(id: event.id, itemID: event.itemID, action: action, date: event.date)
        })
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(backup)
        guard data.count <= maximumBackupBytes else { throw LibraryError.tooLarge }
        return String(decoding: data, as: UTF8.self)
    }

    // Validate the entire backup before inserting anything. Existing IDs always win.
    @discardableResult
    static func importBackup(_ text: String, in context: ModelContext) throws -> Int {
        let data = Data(text.utf8)
        guard data.count <= maximumBackupBytes else { throw LibraryError.tooLarge }
        let backup = try JSONDecoder().decode(LibraryBackup.self, from: data)
        guard backup.schemaVersion == 1,
              Set(backup.items.map(\.id)).count == backup.items.count,
              Set(backup.events.map(\.id)).count == backup.events.count else { throw LibraryError.invalidBackup }
        let kinds = Dictionary(uniqueKeysWithValues: backup.items.map { ($0.id, $0.kind) })
        for item in backup.items {
            _ = try validate(title: item.title, kind: item.kind, link: item.link)
            guard item.kind != .bookmark || item.watchedAt == nil else { throw LibraryError.invalidBackup }
        }
        for event in backup.events {
            guard let kind = kinds[event.itemID],
                  kind != .bookmark || event.action == .openedLink else { throw LibraryError.invalidBackup }
        }

        let existing = try context.fetch(FetchDescriptor<LibraryItem>())
        let existingIDs = Set(existing.map(\.id))
        let existingEventIDs = Set(try context.fetch(FetchDescriptor<LibraryEvent>()).map(\.id))
        // Only restore events for newly imported items. Do not resurrect cleared history
        // or mix histories when an existing item has the same ID.
        let newItems = backup.items.filter { !existingIDs.contains($0.id) }
        let newIDs = Set(newItems.map(\.id))
        for item in newItems {
            let (title, link) = try validate(title: item.title, kind: item.kind, link: item.link)
            context.insert(LibraryItem(id: item.id, title: title, kind: item.kind, link: link,
                                       createdAt: item.createdAt, watchedAt: item.watchedAt))
        }
        for event in backup.events where newIDs.contains(event.itemID) && !existingEventIDs.contains(event.id) {
            context.insert(LibraryEvent(id: event.id, itemID: event.itemID, action: event.action, date: event.date))
        }
        try save(context)
        return newItems.count
    }

    private static func save(_ context: ModelContext) throws {
        do { try context.save() }
        catch { context.rollback(); throw error }
    }
}
