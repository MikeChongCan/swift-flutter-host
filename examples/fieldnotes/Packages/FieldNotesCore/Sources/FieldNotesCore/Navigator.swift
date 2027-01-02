import Foundation
import Observation

/// Where the user is. Links, buttons and rows all change this one value.
@MainActor
@Observable
public final class Navigator {
    public enum Tab: Hashable, Sendable {
        case journal, insights, settings
    }

    public var tab = Tab.journal
    /// The entries on the journal's stack.
    public var path: [UUID] = []
    /// The open editor.
    public var draft: EntryDraft?
    /// A link that this app does not understand.
    public var rejectedLink: URL?
    /// A link that arrived while the editor was open. It waits: typed text is worth more than a link.
    public private(set) var waitingLink: DeepLink?

    public init() {}

    public func edit(_ entry: Entry, in store: FieldNotesStore) async {
        guard let loaded = await store.draft(editing: entry), draft == nil else { return }
        draft = loaded
    }

    public func open(_ url: URL, in store: FieldNotesStore) {
        guard let link = DeepLink(url) else {
            rejectedLink = url
            return
        }
        open(link, in: store)
    }

    private func open(_ link: DeepLink, in store: FieldNotesStore) {
        guard draft == nil else {
            waitingLink = link
            return
        }
        switch link {
        case .entry(let id): show(id)
        case .new(let title, let activity):
            tab = .journal
            draft = store.newDraft(title: title, activity: activity)
        }
    }

    public func show(_ entry: UUID) {
        tab = .journal
        if path.last != entry { path = [entry] }
    }

    /// The editor is off the screen. Now a waiting link can open.
    public func editorDidClose(in store: FieldNotesStore) {
        guard let link = waitingLink else { return }
        waitingLink = nil
        open(link, in: store)
    }

    /// After a delete nothing may show the entry any more.
    public func leave(_ entry: UUID) {
        path.removeAll { $0 == entry }
    }
}
