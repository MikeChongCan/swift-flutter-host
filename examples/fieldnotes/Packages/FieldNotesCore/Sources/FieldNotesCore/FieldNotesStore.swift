import Foundation
import LocalData
import Observation

/// What the screens show. It follows the database: a change from any screen arrives through the observed query.
@MainActor
@Observable
public final class FieldNotesStore {
    public let repository: JournalRepository
    public let reminders: any ReminderScheduling
    public let isDemo: Bool

    public private(set) var rows: [JournalRow] = []
    public private(set) var sections: [JournalSection] = []
    public private(set) var tags: [Tag] = []
    public private(set) var tagIDsByEntry: [UUID: Set<UUID>] = [:]
    public private(set) var isLoaded = false
    /// Counts the changes of the journal, for screens that compute something from all of it.
    public private(set) var revision = 0
    public private(set) var reminderPermission: ReminderPermission?
    /// The last entry that was deleted, until the user closes the offer to undo.
    public private(set) var deleted: DeletedEntry?
    /// The last thing that went wrong, until the user has read it.
    public var problem: JournalProblem?

    public var filter = JournalFilter() {
        didSet { if filter != oldValue { observeRows() } }
    }

    public var preferences: Preferences {
        didSet { if preferences != oldValue { savePreferences() } }
    }

    private let clock: @Sendable () -> Date
    private let currentCalendar: @Sendable () -> Calendar
    @ObservationIgnored private var tasks: [Task<Void, Never>] = []
    @ObservationIgnored private var rowsTask: Task<Void, Never>?
    @ObservationIgnored private var saving: Task<Void, Never>?
    @ObservationIgnored private var reminding: Task<Void, Never>?

    public var now: Date { clock() }
    public var calendar: Calendar { currentCalendar() }
    public var units: UnitSystem { preferences.units }

    private init(
        repository: JournalRepository, preferences: Preferences, reminders: any ReminderScheduling, isDemo: Bool,
        now: @escaping @Sendable () -> Date, calendar: @escaping @Sendable () -> Calendar
    ) {
        self.repository = repository
        self.preferences = preferences
        self.reminders = reminders
        self.isDemo = isDemo
        clock = now
        currentCalendar = calendar
        observeRows()
        observe(Tag.self, "ORDER BY searchText") { $0.tags = $1 }
        observe(EntryTag.self, "") { store, links in
            store.tagIDsByEntry = Dictionary(grouping: links, by: \.entryID).mapValues { Set($0.map(\.tagID)) }
        }
    }

    /// Opens the journal in the file, or a fresh one in memory when there is no URL.
    public static func open(
        at url: URL?, reminders: any ReminderScheduling, isDemo: Bool = false, locale: Locale = .current,
        now: @escaping @Sendable () -> Date = { Date() }, calendar: @escaping @Sendable () -> Calendar = { .autoupdatingCurrent }
    ) async throws -> FieldNotesStore {
        let repository = try await JournalRepository.open(at: url)
        if isDemo { try await repository.replaceJournal(with: DemoSeed.contents(calendar: calendar())) }
        let preferences = try await repository.preferences() ?? .initial(for: locale)
        return FieldNotesStore(
            repository: repository, preferences: preferences, reminders: reminders, isDemo: isDemo, now: now, calendar: calendar)
    }

    isolated deinit {
        rowsTask?.cancel()
        tasks.forEach { $0.cancel() }
    }

    // MARK: Following the database

    private func observeRows() {
        rowsTask?.cancel()
        let stream = repository.observeRows(matching: filter)
        let order = filter.order
        rowsTask = follow(stream) { store, rows in
            store.show(rows, order: order)
        }
    }

    private func observe<R: LocalRecord>(_ type: R.Type, _ query: SQL, _ update: @escaping @MainActor (FieldNotesStore, [R]) -> Void) {
        tasks.append(follow(repository.database.observe(type, query), update))
    }

    private func follow<R: Sendable>(
        _ stream: AsyncThrowingStream<[R], Error>, _ update: @escaping @MainActor (FieldNotesStore, [R]) -> Void
    ) -> Task<Void, Never> {
        Task { [weak self] in
            do {
                for try await values in stream {
                    guard !Task.isCancelled, let self else { return }
                    update(self, values)
                }
            } catch {
                guard !Task.isCancelled else { return }
                self?.report(error)
            }
        }
    }

    private func show(_ rows: [JournalRow], order: JournalFilter.Order) {
        self.rows = rows
        sections = JournalSection.sections(of: rows, order: order, calendar: calendar)
        isLoaded = true
        revision += 1
    }

    /// Reads the journal again, for pull to refresh. Months are cut anew, which matters after a time zone change.
    public func refresh() async {
        let filter = filter
        await attempt {
            let rows = try await self.repository.rows(matching: filter)
            // The user may have typed on while the query ran. The observed query has the newer answer then.
            if filter == self.filter { self.show(rows, order: filter.order) }
        }
    }

    // MARK: Entries

    public func tags(of entry: UUID) -> [Tag] {
        let ids = tagIDsByEntry[entry, default: []]
        return tags.filter { ids.contains($0.id) }
    }

    /// Starts with the activity of the newest outing in the list. The first row can be an old one that is pinned.
    public func newDraft(title: String = "", activity: Activity? = nil) -> EntryDraft {
        let newest = rows.max { $0.entry.startedAt < $1.entry.startedAt }
        return EntryDraft(now: now, title: title, activity: activity ?? newest?.entry.activity ?? .hike)
    }

    /// The list and its tag links arrive separately. Saving a draft replaces all links.
    public func draft(editing entry: Entry) async -> EntryDraft? {
        var draft: EntryDraft?
        await attempt {
            let ids = try await self.repository.tagIDs(of: entry.id)
            draft = EntryDraft(editing: entry, tagIDs: ids)
        }
        return draft
    }

    /// True when the editor can close.
    public func save(_ draft: EntryDraft) async -> Bool {
        await attempt { try await self.repository.save(draft, now: self.now) }
    }

    public func togglePin(_ entry: Entry) async {
        await attempt { try await self.repository.setPinned(!entry.isPinned, entry: entry.id) }
    }

    public func toggleArchive(_ entry: Entry) async {
        await attempt { try await self.repository.setArchived(!entry.isArchived, entry: entry.id) }
    }

    public func delete(_ entry: Entry) async {
        await attempt { self.deleted = try await self.repository.delete(entry: entry.id) }
    }

    public func undoDelete() async {
        guard let deleted else { return }
        if await attempt({ try await self.repository.restore(deleted) }) { dismissUndo() }
    }

    public func dismissUndo() { deleted = nil }

    // MARK: Tags

    /// The new tag, or nil with `problem` set.
    public func addTag(named name: String) async -> Tag? {
        var tag: Tag?
        await attempt { tag = try await self.repository.addTag(named: name) }
        return tag
    }

    @discardableResult
    public func update(_ tag: Tag) async -> Bool {
        await attempt { try await self.repository.update(tag) }
    }

    public func delete(_ tag: Tag) async {
        filter.tagIDs.remove(tag.id)
        await attempt { try await self.repository.delete(tag) }
    }

    // MARK: Insights and export

    public func statistics(for range: InsightsRange) async -> Statistics? {
        var statistics: Statistics?
        await attempt {
            statistics = try await self.repository.statistics(for: range, now: self.now, calendar: self.calendar)
        }
        return statistics
    }

    public func export(_ format: ExportFormat, labels: ExportLabels, locale: Locale) async -> ExportedJournal? {
        var exported: ExportedJournal?
        await attempt {
            let contents = try await self.repository.contents()
            let export = JournalExport(contents: contents, units: self.units, labels: labels, locale: locale, timeZone: self.calendar.timeZone)
            exported = ExportedJournal(text: try export.text(format), entryCount: contents.entries.count)
        }
        return exported
    }

    // MARK: Settings

    private func savePreferences() {
        // Saves follow each other, so that the last choice is the one in the file.
        saving = Task { [repository, preferences, saving, weak self] in
            await saving?.value
            do { try await repository.save(preferences) } catch { self?.report(error) }
        }
    }

    /// Waits until every change of the settings is in the file.
    public func flushPreferences() async { await saving?.value }

    public func loadReminderPermission() async {
        reminderPermission = await reminders.permission()
    }

    /// Turns the reminder on only if the system will show it. A refusal leaves it off and says so.
    /// A time picker sends many values. They take effect in the order of the calls, so the last one stays.
    /// Not `async`, because the order of calls from different tasks is open.
    @discardableResult
    public func setReminder(_ schedule: ReminderSchedule) -> Task<Void, Never> {
        let task = Task { [reminding] in
            await reminding?.value
            await applyReminder(schedule)
        }
        reminding = task
        return task
    }

    private func applyReminder(_ schedule: ReminderSchedule) async {
        var schedule = schedule
        await attempt {
            if schedule.isEnabled {
                var permission = await self.reminders.permission()
                if permission == .notAsked { permission = try await self.reminders.requestPermission() }
                self.reminderPermission = permission
                schedule.isEnabled = permission == .granted
            }
            try await self.reminders.apply(schedule)
            self.preferences.reminder = schedule
        }
    }

    /// Fills the journal with the sample entries. It replaces what is there, so the caller asks first.
    public func loadSamples() async {
        // In demo mode the clock stands still at the seed's date. In a real journal the samples end today.
        let date = isDemo ? DemoSeed.date : now
        await replaceJournal(with: DemoSeed.contents(endingAt: date, calendar: calendar))
    }

    public func eraseJournal() async {
        await replaceJournal(with: JournalContents(entries: [], tags: []))
    }

    private func replaceJournal(with contents: JournalContents) async {
        dismissUndo()
        filter = JournalFilter()
        await attempt { try await self.repository.replaceJournal(with: contents) }
    }

    // MARK: Problems

    @discardableResult
    private func attempt(_ work: () async throws -> Void) async -> Bool {
        do {
            try await work()
            return true
        } catch {
            report(error)
            return false
        }
    }

    private func report(_ error: any Error) {
        problem = JournalProblem(error)
    }
}
