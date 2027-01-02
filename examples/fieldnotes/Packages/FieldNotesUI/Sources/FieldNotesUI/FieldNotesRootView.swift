import FieldNotesCore
import LocalDataUI
import SwiftUI

public struct FieldNotesRootView: View {
    private let launch: FieldNotesLaunch

    public init(launch: FieldNotesLaunch) {
        self.launch = launch
    }

    public var body: some View {
        Group {
            switch launch.phase {
            case .opening:
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .ready(let store):
                MainView(store: store, launch: launch)
            case .failed(let reason):
                ContentUnavailableView {
                    Label(localized("The journal did not open"), systemImage: "exclamationmark.triangle")
                } description: {
                    Text(localized("Your entries are still in the file. Nothing was changed."))
                    Text(reason).font(.footnote)
                } actions: {
                    Button(localized("Try again")) { Task { await launch.open() } }
                        .buttonStyle(.borderedProminent)
                }
            }
        }
        .tint(Theme.accent)
        .task { await launch.open() }
        .onOpenURL { launch.receive($0) }
    }
}

extension FieldNotesLaunch {
    /// The app on a device: the file in Application Support, and the system's notifications.
    public convenience init(demo: Bool) {
        // The system may hand over a tapped notification as soon as the app runs, so the delegate must exist from the start.
        let reminders = demo ? nil : UserNotificationReminders()
        self.init(demo: demo, url: Self.defaultURL) {
            if let reminders { reminders } else { InMemoryReminders() }
        }
        reminders?.onOpen = { [weak self] in self?.receive($0) }
    }

    /// Each app has an Application Support folder of its own on phones. On a computer all apps share it.
    private static var defaultURL: URL {
        #if os(Windows) || os(macOS) || os(Linux)
        let folder = URL.applicationSupportDirectory.appendingPathComponent("FieldNotes")
        #else
        let folder = URL.applicationSupportDirectory
        #endif
        return folder.appendingPathComponent("journal.sqlite")
    }
}

private struct MainView: View {
    @Bindable var store: FieldNotesStore
    let launch: FieldNotesLaunch
    @State private var navigator = Navigator()

    var body: some View {
        TabView(selection: $navigator.tab) {
            SwiftUI.Tab(localized("Journal"), systemImage: "book", value: Navigator.Tab.journal) {
                JournalView(store: store, navigator: navigator)
            }
            SwiftUI.Tab(localized("Insights"), systemImage: "chart.bar", value: Navigator.Tab.insights) {
                InsightsView(store: store, navigator: navigator)
            }
            SwiftUI.Tab(localized("Settings"), systemImage: "gearshape", value: Navigator.Tab.settings) {
                SettingsView(store: store)
            }
        }
        .sheet(item: $navigator.draft, onDismiss: { navigator.editorDidClose(in: store) }) { draft in
            EditorView(store: store, draft: draft)
        }
        // The editor covers this page and shows its problems itself.
        .problemAlert(store, isCovered: navigator.draft != nil)
        .alert(localized("This link leads nowhere"), isPresented: isShowingRejectedLink, presenting: navigator.rejectedLink) { _ in
            Button(localized("OK")) {}
        } message: { link in
            Text(link.absoluteString)
        }
        .localDatabase(store.repository.database)
        .preferredColorScheme(store.preferences.appearance.colorScheme)
        .onChange(of: launch.links, initial: true) {
            for link in launch.takeLinks() { navigator.open(link, in: store) }
        }
    }

    private var isShowingRejectedLink: Binding<Bool> {
        Binding { navigator.rejectedLink != nil } set: { if !$0 { navigator.rejectedLink = nil } }
    }
}
