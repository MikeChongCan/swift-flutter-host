import LocalData

/// The history of the file. Append steps; never change one that has shipped.
public enum FieldNotesSchema {
    public static let migrations: [Migration] = [
        Migration("entries") { tx in
            try tx.execute("""
                CREATE TABLE entries (
                    id TEXT PRIMARY KEY NOT NULL,
                    title TEXT NOT NULL,
                    place TEXT NOT NULL,
                    notes TEXT NOT NULL,
                    activity TEXT NOT NULL,
                    startedAt REAL NOT NULL,
                    duration REAL NOT NULL,
                    distance REAL NOT NULL,
                    elevationGain REAL NOT NULL,
                    rating INTEGER NOT NULL,
                    createdAt REAL NOT NULL,
                    updatedAt REAL NOT NULL
                )
                """)
            try tx.execute("CREATE INDEX entries_by_start ON entries(startedAt DESC)")
        },
        Migration("tags") { tx in
            try tx.execute("CREATE TABLE tags (id TEXT PRIMARY KEY NOT NULL, name TEXT NOT NULL, color TEXT NOT NULL)")
            try tx.execute("""
                CREATE TABLE entry_tags (
                    id TEXT PRIMARY KEY NOT NULL,
                    entryID TEXT NOT NULL REFERENCES entries(id) ON DELETE CASCADE,
                    tagID TEXT NOT NULL REFERENCES tags(id) ON DELETE CASCADE
                )
                """)
            try tx.execute("CREATE INDEX entry_tags_by_entry ON entry_tags(entryID)")
            try tx.execute("CREATE INDEX entry_tags_by_tag ON entry_tags(tagID)")
        },
        Migration("weather") { tx in
            try tx.execute("ALTER TABLE entries ADD COLUMN weather TEXT NOT NULL DEFAULT 'clear'")
            try tx.execute("ALTER TABLE entries ADD COLUMN temperature REAL")
        },
        Migration("pin and archive") { tx in
            try tx.execute("ALTER TABLE entries ADD COLUMN isPinned INTEGER NOT NULL DEFAULT 0")
            try tx.execute("ALTER TABLE entries ADD COLUMN isArchived INTEGER NOT NULL DEFAULT 0")
        },
        Migration("photos") { tx in
            try tx.execute("""
                CREATE TABLE photos (
                    id TEXT PRIMARY KEY NOT NULL REFERENCES entries(id) ON DELETE CASCADE,
                    data BLOB NOT NULL
                )
                """)
        },
        Migration("preferences") { tx in
            try tx.execute("""
                CREATE TABLE preferences (
                    id TEXT PRIMARY KEY NOT NULL,
                    appearance TEXT NOT NULL,
                    units TEXT NOT NULL,
                    reminder TEXT NOT NULL
                )
                """)
        },
        Migration("search text") { tx in
            try tx.execute("ALTER TABLE entries ADD COLUMN searchText TEXT NOT NULL DEFAULT ''")
            try tx.execute("ALTER TABLE tags ADD COLUMN searchText TEXT NOT NULL DEFAULT ''")
            // SQLite cannot fold accents, so the old rows pass through Swift once.
            for var entry in try tx.fetch(EntryBeforeSearch.self) {
                entry.searchText = SearchText.key(entry.title, entry.place, entry.notes)
                try tx.update(entry)
            }
            for var tag in try tx.fetch(TagBeforeSearch.self) {
                tag.searchText = SearchText.key(tag.name)
                try tx.update(tag)
            }
            // Two spellings of one name were possible before. The older row keeps the entries of both.
            try tx.execute("""
                INSERT OR IGNORE INTO entry_tags (id, entryID, tagID)
                SELECT entryID || '/' || kept.id, entryID, kept.id FROM entry_tags
                JOIN tags AS twin ON twin.id = entry_tags.tagID
                JOIN tags AS kept ON kept.searchText = twin.searchText AND kept.rowid < twin.rowid
                """)
            try tx.execute("DELETE FROM tags WHERE EXISTS (SELECT 1 FROM tags AS kept WHERE kept.searchText = tags.searchText AND kept.rowid < tags.rowid)")
            try tx.execute("CREATE UNIQUE INDEX tags_by_name ON tags(searchText)")
        }
    ]
}

// What the last step reads and writes. `Entry` and `Tag` can gain columns later; a shipped step cannot know those.
private struct EntryBeforeSearch: LocalRecord {
    static let table = "entries"
    let id: String
    let title: String
    let place: String
    let notes: String
    var searchText: String
}

private struct TagBeforeSearch: LocalRecord {
    static let table = "tags"
    let id: String
    let name: String
    var searchText: String
}
