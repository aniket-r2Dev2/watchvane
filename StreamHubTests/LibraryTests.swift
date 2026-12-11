import Foundation
import SwiftData
import Testing
@testable import StreamHub

@MainActor struct LibraryTests {
    @Test func watchlistStatusHistoryAndPrivacy() throws {
        let container = try LibraryPersistence.makeContainer(inMemory: true)
        let context = container.mainContext
        let movie = try LibraryRepository.add(title: "  Example movie ", kind: .movie, link: nil, in: context)
        let bookmark = try LibraryRepository.add(title: "Official site", kind: .bookmark, link: "https://example.org", in: context)
        #expect(movie.title == "Example movie")
        #expect(LibraryStatistics(items: [movie, bookmark]).watchlist == 1)
        let now = Date(timeIntervalSince1970: 10000)
        try LibraryRepository.toggleWatched(movie, in: context, now: now)
        #expect(movie.watchedAt == now)
        #expect(LibraryStatistics(items: [movie, bookmark]).watched == 1)
        try LibraryRepository.recordLinkRequest(bookmark, in: context, now: now)
        #expect(try context.fetchCount(FetchDescriptor<LibraryEvent>()) == 2)
        #expect(bookmark.watchedAt == nil)
        #expect(throws: LibraryError.self) { try LibraryRepository.toggleWatched(bookmark, in: context) }
        try LibraryRepository.clearHistory(in: context)
        #expect(try context.fetchCount(FetchDescriptor<LibraryEvent>()) == 0)
        #expect(movie.watchedAt == now)
        try LibraryRepository.toggleWatched(movie, in: context)
        #expect(movie.watchedAt == nil)
        try LibraryRepository.remove(movie, in: context)
        #expect(try context.fetchCount(FetchDescriptor<LibraryItem>()) == 1)
        #expect(try context.fetchCount(FetchDescriptor<LibraryEvent>()) == 0)
    }

    @Test func rejectsUnsafeLinksAndInvalidEntries() throws {
        let container = try LibraryPersistence.makeContainer(inMemory: true)
        let context = container.mainContext
        for link in ["http://example.org", "file:///tmp/a", "https://user:pass@example.org", "javascript:alert(1)"] {
            #expect(throws: LibraryError.self) {
                try LibraryRepository.add(title: "Invalid", kind: .bookmark, link: link, in: context)
            }
        }
        #expect(throws: LibraryError.self) {
            try LibraryRepository.add(title: " ", kind: .movie, link: nil, in: context)
        }
        #expect(throws: LibraryError.self) {
            try LibraryRepository.add(title: "Bookmark", kind: .bookmark, link: nil, in: context)
        }
        #expect(try context.fetchCount(FetchDescriptor<LibraryItem>()) == 0)
    }

    @Test func backupRoundTripIsIdempotentAndKeepsLocalChanges() throws {
        let original = try LibraryPersistence.makeContainer(inMemory: true)
        let movie = try LibraryRepository.add(title: "Movie", kind: .movie, link: "https://example.org/movie", in: original.mainContext)
        try LibraryRepository.toggleWatched(movie, in: original.mainContext)
        let backup = try LibraryRepository.export(in: original.mainContext)
        let restored = try LibraryPersistence.makeContainer(inMemory: true)
        let context = restored.mainContext
        #expect(try LibraryRepository.importBackup(backup, in: context) == 1)
        let item = try #require(context.fetch(FetchDescriptor<LibraryItem>()).first)
        #expect(item.id == movie.id)
        #expect(item.watchedAt == movie.watchedAt)
        #expect(try context.fetchCount(FetchDescriptor<LibraryEvent>()) == 1)
        try LibraryRepository.edit(item, title: "Edited locally", link: nil, in: context)
        try LibraryRepository.clearHistory(in: context)
        #expect(try LibraryRepository.importBackup(backup, in: context) == 0)
        #expect(item.title == "Edited locally")
        #expect(try context.fetchCount(FetchDescriptor<LibraryEvent>()) == 0)
    }

    @Test func invalidBackupDoesNotPartiallyImport() throws {
        let container = try LibraryPersistence.makeContainer(inMemory: true)
        let context = container.mainContext
        let valid = LibraryBackup.Item(id: UUID(), title: "Good", kind: .movie, link: nil, createdAt: Date(), watchedAt: nil)
        let invalid = LibraryBackup.Item(id: UUID(), title: "Bad", kind: .bookmark, link: "http://example.org", createdAt: Date(), watchedAt: nil)
        let backup = LibraryBackup(schemaVersion: 1, items: [valid, invalid], events: [])
        let text = String(decoding: try JSONEncoder().encode(backup), as: UTF8.self)
        #expect(throws: LibraryError.self) { try LibraryRepository.importBackup(text, in: context) }
        #expect(try context.fetchCount(FetchDescriptor<LibraryItem>()) == 0)
        let dangling = LibraryBackup.Event(id: UUID(), itemID: UUID(), action: .markedWatched, date: Date())
        let invalidHistory = LibraryBackup(schemaVersion: 1, items: [valid], events: [dangling])
        let historyText = String(decoding: try JSONEncoder().encode(invalidHistory), as: UTF8.self)
        #expect(throws: LibraryError.self) { try LibraryRepository.importBackup(historyText, in: context) }
        #expect(try context.fetchCount(FetchDescriptor<LibraryItem>()) == 0)
    }

    @Test func dataPersistsAcrossContainerReopen() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let schema = Schema(versionedSchema: LibrarySchema.self)
        let configuration = ModelConfiguration("TestLibrary", schema: schema, url: directory.appendingPathComponent("library.store"), cloudKitDatabase: .none)
        let id: UUID
        do {
            let container = try ModelContainer(for: schema, migrationPlan: LibraryMigrationPlan.self, configurations: [configuration])
            let item = try LibraryRepository.add(title: "Persistent", kind: .show, link: nil, in: container.mainContext)
            id = item.id
            try LibraryRepository.toggleWatched(item, in: container.mainContext)
        }
        let reopened = try ModelContainer(for: schema, migrationPlan: LibraryMigrationPlan.self, configurations: [configuration])
        let item = try #require(reopened.mainContext.fetch(FetchDescriptor<LibraryItem>()).first)
        #expect(item.id == id)
        #expect(item.watchedAt != nil)
        #expect(try reopened.mainContext.fetchCount(FetchDescriptor<LibraryEvent>()) == 1)
    }
    @Test func acceptsWebBackupWithNativeDateEncodingAndWebExtension() throws {
        let text = """
        {
          "schemaVersion": 1,
          "items": [
            {
              "id": "11111111-1111-4111-8111-111111111111",
              "title": "Interoperable movie",
              "kind": "movie",
              "link": "https://example.org/movie",
              "createdAt": 0,
              "watchedAt": 2
            },
            {
              "id": "44444444-4444-4444-8444-444444444444",
              "title": "A show with optional fields omitted",
              "kind": "show",
              "createdAt": 3
            }
          ],
          "events": [
            {
              "id": "22222222-2222-4222-8222-222222222222",
              "itemID": "11111111-1111-4111-8111-111111111111",
              "action": "markedWatched",
              "date": 2
            }
          ],
          "webExtension": {
            "schemaVersion": 1,
            "favoritePlatformIDs": ["33333333-3333-4333-8333-333333333333"]
          }
        }
        """
        let container = try LibraryPersistence.makeContainer(inMemory: true)
        let context = container.mainContext
        #expect(try LibraryRepository.importBackup(text, in: context) == 2)
        let items = try context.fetch(FetchDescriptor<LibraryItem>())
        let movie = try #require(items.first { $0.title == "Interoperable movie" })
        let show = try #require(items.first { $0.title == "A show with optional fields omitted" })
        #expect(movie.createdAt == Date(timeIntervalSinceReferenceDate: 0))
        #expect(movie.watchedAt == Date(timeIntervalSinceReferenceDate: 2))
        #expect(show.link == nil)
        #expect(show.watchedAt == nil)
        #expect(try context.fetchCount(FetchDescriptor<LibraryEvent>()) == 1)
    }
}

@MainActor struct LibraryPrivacyResetTests {
    @Test func clearAllRemovesItemsAndEventsAndIsIdempotent() throws {
        let container = try LibraryPersistence.makeContainer(inMemory: true)
        let context = container.mainContext
        let movie = try LibraryRepository.add(title: "Private title", kind: .movie, link: nil, in: context)
        try LibraryRepository.toggleWatched(movie, in: context)
        let bookmark = try LibraryRepository.add(title: "Private link", kind: .bookmark, link: "https://example.org", in: context)
        try LibraryRepository.recordLinkRequest(bookmark, in: context)
        try LibraryRepository.clearAll(in: context)
        try LibraryRepository.clearAll(in: context)
        #expect(try context.fetchCount(FetchDescriptor<LibraryItem>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<LibraryEvent>()) == 0)
        let text = try LibraryRepository.export(in: context)
        let backup = try JSONDecoder().decode(LibraryBackup.self, from: Data(text.utf8))
        #expect(backup.items.isEmpty && backup.events.isEmpty)
        let new = try LibraryRepository.add(title: "New title", kind: .show, link: nil, in: context)
        #expect(new.title == "New title")
    }
}
