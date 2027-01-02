import Foundation
import Observation

/// Opening a database takes a moment and can fail. The root view shows each of these states.
@MainActor
@Observable
public final class FieldNotesLaunch {
    public enum Phase {
        case opening
        case ready(FieldNotesStore)
        case failed(String)
    }

    public private(set) var phase = Phase.opening
    /// Links that arrived and no screen has taken yet. The first can come before the journal is open.
    public private(set) var links: [URL] = []
    private let demo: Bool
    private let url: URL
    private let makeReminders: @MainActor @Sendable () -> any ReminderScheduling
    @ObservationIgnored private var isOpening = false

    /// Demo mode keeps everything in memory, with a clock that stands still.
    public init(demo: Bool, url: URL, reminders: @escaping @MainActor @Sendable () -> any ReminderScheduling) {
        self.demo = demo
        self.url = url
        makeReminders = reminders
    }

    /// A new Dart isolate can attach while the previous scene still has the journal open.
    public static func forAttachment(
        demo: Bool, persistent: inout FieldNotesLaunch?, make: @MainActor (Bool) -> FieldNotesLaunch
    ) -> FieldNotesLaunch {
        if demo { return make(true) }
        if let persistent { return persistent }
        let launch = make(false)
        persistent = launch
        return launch
    }

    /// Also the action of "Try again". A view that appears twice opens the file once.
    public func open() async {
        if case .ready = phase { return }
        guard !isOpening else { return }
        isOpening = true
        defer { isOpening = false }
        phase = .opening
        do {
            let store = demo
                ? try await FieldNotesStore.open(at: nil, reminders: InMemoryReminders(), isDemo: true, now: { DemoSeed.date })
                : try await FieldNotesStore.open(at: url, reminders: makeReminders())
            phase = .ready(store)
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    public func receive(_ link: URL) { links.append(link) }

    public func takeLinks() -> [URL] {
        defer { links = [] }
        return links
    }
}
