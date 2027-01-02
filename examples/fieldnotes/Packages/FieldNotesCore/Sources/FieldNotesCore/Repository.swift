import Foundation
import LocalData

public enum JournalError: Error, Equatable {
    case invalidDraft(Set<EntryDraft.Problem>)
    case emptyTagName
    case duplicateTag(String)
    case entryNotFound
}

/// What a screen can say about a failure: our own errors in the language of the app, the others in the words of the system.
public enum JournalProblem: Equatable, Sendable {
    case journal(JournalError)
    case system(String)

    init(_ error: any Error) {
        self = if let error = error as? JournalError { .journal(error) } else { .system(error.localizedDescription) }
    }
}

/// All reading and writing of the journal. Each method is one transaction.
public struct JournalRepository: Sendable {
    public let database: Database

    /// Without a URL the journal lives in memory, as in demo mode and in tests.
    public static func open(at url: URL?) async throws -> JournalRepository {
        JournalRepository(database: try await Database(url: url, migrations: FieldNotesSchema.migrations))
    }

    // MARK: Entries

    public func rows(matching filter: JournalFilter) async throws -> [JournalRow] {
        try await database.fetch(JournalRow.self, filter.query)
    }

    public func observeRows(matching filter: JournalFilter) -> AsyncThrowingStream<[JournalRow], Error> {
        database.observe(JournalRow.self, filter.query)
    }

    public func entry(_ id: UUID) async throws -> Entry? {
        try await database.fetch(Entry.self, "WHERE id = \(id)").first
    }

    public func photo(of id: UUID) async throws -> Data? {
        try await database.fetch(EntryPhoto.self, "WHERE id = \(id)").first?.data
    }

    @discardableResult
    public func save(_ draft: EntryDraft, now: Date) async throws -> Entry {
        let problems = draft.problems(now: now)
        guard problems.isEmpty else { throw JournalError.invalidDraft(problems) }
        return try await database.write { tx in
            var entry = draft.entry(now: now)
            // The journal may have pinned or archived the entry while the editor was open.
            if let current = try tx.fetch(Entry.self, "WHERE id = \(entry.id)").first {
                entry.isPinned = current.isPinned
                entry.isArchived = current.isArchived
            }
            try tx.save(entry)
            try tx.execute("DELETE FROM entry_tags WHERE entryID = \(entry.id)")
            // A tag can be deleted while the editor is open. Only the ones that still exist are kept.
            for tag in try tx.fetch(Tag.self) where draft.tagIDs.contains(tag.id) {
                try tx.insert(EntryTag(entryID: entry.id, tagID: tag.id))
            }
            switch draft.photo {
            case .keep: break
            case .remove: try tx.execute("DELETE FROM photos WHERE id = \(entry.id)")
            case .replace(let data): try tx.save(EntryPhoto(entryID: entry.id, data: data))
            }
            return entry
        }
    }

    public func setPinned(_ isPinned: Bool, entry id: UUID) async throws {
        try await database.execute("UPDATE entries SET isPinned = \(isPinned) WHERE id = \(id)")
    }

    /// An archived entry gives up its pin: it must not come back on top.
    public func setArchived(_ isArchived: Bool, entry id: UUID) async throws {
        try await database.execute("UPDATE entries SET isArchived = \(isArchived), isPinned = isPinned AND NOT \(isArchived) WHERE id = \(id)")
    }

    /// Takes the entry out and hands back all of it, so that undo can restore the same entry with photo and tags.
    public func delete(entry id: UUID) async throws -> DeletedEntry {
        try await database.write { tx in
            guard let entry = try tx.fetch(Entry.self, "WHERE id = \(id)").first else { throw JournalError.entryNotFound }
            let deleted = DeletedEntry(
                entry: entry,
                tags: try tx.fetch(EntryTag.self, "WHERE entryID = \(id)"),
                photo: try tx.fetch(EntryPhoto.self, "WHERE id = \(id)").first
            )
            try tx.delete(entry)
            return deleted
        }
    }

    public func restore(_ deleted: DeletedEntry) async throws {
        try await database.write { tx in
            try tx.save(deleted.entry)
            let existing = Set(try tx.fetch(Tag.self).map(\.id))
            for link in deleted.tags where existing.contains(link.tagID) { try tx.save(link) }
            if let photo = deleted.photo { try tx.save(photo) }
        }
    }

    // MARK: Tags

    public func tags() async throws -> [Tag] {
        try await database.fetch(Tag.self, "ORDER BY searchText")
    }

    public func addTag(named name: String) async throws -> Tag {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw JournalError.emptyTagName }
        return try await database.write { tx in
            let tag = Tag(name: name, color: .next(after: try tx.count(Tag.self)))
            guard try tx.count(Tag.self, "WHERE searchText = \(tag.searchText)") == 0 else { throw JournalError.duplicateTag(name) }
            try tx.insert(tag)
            return tag
        }
    }

    public func update(_ tag: Tag) async throws {
        var tag = tag
        tag.name = tag.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !tag.name.isEmpty else { throw JournalError.emptyTagName }
        tag.refreshSearchText()
        try await database.write { [tag] tx in
            guard try tx.count(Tag.self, "WHERE searchText = \(tag.searchText) AND id <> \(tag.id)") == 0 else {
                throw JournalError.duplicateTag(tag.name)
            }
            try tx.update(tag)
        }
    }

    public func delete(_ tag: Tag) async throws { try await database.delete(tag) }

    public func tagIDs(of entry: UUID) async throws -> Set<UUID> {
        Set(try await database.fetch(EntryTag.self, "WHERE entryID = \(entry)").map(\.tagID))
    }

    // MARK: Statistics

    /// Archived entries count too: the distance was walked.
    public func statistics(for range: InsightsRange, now: Date, calendar: Calendar) async throws -> Statistics {
        let interval = range.interval(now: now, calendar: calendar)
        let before = range.previousInterval(now: now, calendar: calendar)
        let entries = try await entries(in: interval)
        let previous: [Entry]? = if let before { try await self.entries(in: before) } else { nil }
        return Statistics(entries: entries, previous: previous, interval: interval, now: now, calendar: calendar)
    }

    private func entries(in interval: DateInterval?) async throws -> [Entry] {
        guard let interval else { return try await database.fetch(Entry.self) }
        return try await database.fetch(Entry.self, "WHERE startedAt >= \(interval.start) AND startedAt < \(interval.end)")
    }

    // MARK: Preferences

    /// Nil on the first launch.
    public func preferences() async throws -> Preferences? {
        try await database.fetch(Preferences.self).first
    }

    public func save(_ preferences: Preferences) async throws { try await database.save(preferences) }

    // MARK: Everything

    /// Empties the journal and fills it again in one step. The preferences stay.
    public func replaceJournal(with contents: JournalContents) async throws {
        try await database.write { tx in
            try tx.execute("DELETE FROM entries")
            try tx.execute("DELETE FROM tags")
            for tag in contents.tags { try tx.insert(tag) }
            for item in contents.entries {
                try tx.insert(item.entry)
                for tag in item.tagIDs { try tx.insert(EntryTag(entryID: item.entry.id, tagID: tag)) }
            }
        }
    }

    public func contents() async throws -> JournalContents {
        // One write transaction sees one state of all three tables.
        try await database.write { tx in
            let links = Dictionary(grouping: try tx.fetch(EntryTag.self, "ORDER BY tagID"), by: \.entryID)
            return JournalContents(
                entries: try tx.fetch(Entry.self, "ORDER BY startedAt DESC, id").map {
                    JournalContents.Item(entry: $0, tagIDs: links[$0.id, default: []].map(\.tagID))
                },
                tags: try tx.fetch(Tag.self, "ORDER BY searchText")
            )
        }
    }
}

public struct DeletedEntry: Sendable, Equatable {
    public let entry: Entry
    let tags: [EntryTag]
    let photo: EntryPhoto?
}

/// A whole journal in memory, without photos: what the exports write and the samples bring.
public struct JournalContents: Equatable, Sendable {
    public struct Item: Equatable, Sendable {
        public let entry: Entry
        public let tagIDs: [UUID]

        public init(entry: Entry, tagIDs: [UUID] = []) {
            self.entry = entry
            self.tagIDs = tagIDs
        }
    }

    public var entries: [Item]
    public var tags: [Tag]

    public init(entries: [Item], tags: [Tag]) {
        self.entries = entries
        self.tags = tags
    }

    public func tagNames(of item: Item) -> [String] {
        tags.filter { item.tagIDs.contains($0.id) }.map(\.name)
    }
}
