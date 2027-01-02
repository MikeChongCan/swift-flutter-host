import FieldNotesCore
import LocalDataUI
import SwiftUI
import XCTest
@testable import FieldNotesUI
@testable import FlutterBackend

/// Mounts the screens in the session that a phone uses, without a phone: the engine lays them out and the Flutter backend
/// writes its drawing commands. The words must arrive there, and nothing may be reported as unsupported.
///
/// XCTest, because the engine insists on the main thread of the process. On Linux only XCTest runs tests there.
final class ScreenTests: XCTestCase {
    @MainActor private final class Letters: TextMeasuring {
        // The real one is Flutter. One size for all words is enough to lay out a page.
        func measure(_ text: [UInt8], width: CGFloat) -> TextSize? { TextSize(width: 90, height: 20, firstBaseline: 15, lineHeight: 20) }
    }

    /// Lets the main queue work, where the answers of the database arrive.
    @MainActor private func turn() { _ = RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.005)) }

    @MainActor private func check<V: View>(
        _ view: V, shows words: [String], locale: String = "en-US", dark: Bool = false, file: StaticString = #filePath, line: UInt = #line
    ) {
        let log = HostLog.write
        defer { HostLog.write = log }
        nonisolated(unsafe) var lines: [String] = []
        HostLog.write = { lines.append($0) }
        // A phone's width, and so tall that a lazy list builds its last row too.
        let size = CGSize(width: 393, height: 4000)
        let session = Session(id: 7, measurer: Letters(), size: size, pixelRatio: 3, time: 100, phase: .active) {
            ViewGraph(rootView: view.environment(\.colorScheme, dark ? .dark : .light), backend: $0)
        }
        defer { session.tearDown() }
        session.setLocale(locale)
        var written = Data(), missing = words
        for step in 1...2000 where !missing.isEmpty {
            session.frame(time: 100 + Double(step) / 60, size: size, pixelRatio: 3)
            written += session.takeBatch() ?? []
            missing = words.filter { written.range(of: Data($0.utf8)) == nil }
            turn()
        }
        XCTAssertEqual(missing, [], "These words never reached the drawing commands", file: file, line: line)
        XCTAssertEqual(lines.filter { $0.contains("unsupported") }, [], file: file, line: line)
    }

    @MainActor private func demoStore() throws -> FieldNotesStore {
        var result: Result<FieldNotesStore, any Error>?
        Task {
            do {
                result = .success(try await FieldNotesStore.open(at: nil, reminders: InMemoryReminders(), isDemo: true, now: { DemoSeed.date }))
            } catch { result = .failure(error) }
        }
        for _ in 0..<2000 where result == nil { turn() }
        let store = try XCTUnwrap(result).get()
        for _ in 0..<2000 where !store.isLoaded || store.tags.isEmpty || store.tagIDsByEntry.isEmpty { turn() }
        return store
    }

    @MainActor func testTheRootOpensTheDemo() {
        check(FieldNotesRootView(launch: FieldNotesLaunch(demo: true)),
              shows: ["Cranes at the marsh", "First snow on Larch Ridge", "Journal", "Insights", "Settings"])
    }

    @MainActor func testALinkOpensAnEntry() {
        let launch = FieldNotesLaunch(demo: true)
        launch.receive(DeepLink.entry(DemoSeed.contents().entries[0].entry.id).url)
        check(FieldNotesRootView(launch: launch), shows: ["Microspikes", "860 m", "With friends"])
    }

    @MainActor func testALinkOpensTheEditor() {
        let launch = FieldNotesLaunch(demo: true)
        launch.receive(DeepLink.new(title: "Typed elsewhere", activity: .ski).url)
        check(FieldNotesRootView(launch: launch), shows: ["New entry", "Typed elsewhere", "Conditions"])
    }

    @MainActor func testAWrongLinkSaysSo() {
        let launch = FieldNotesLaunch(demo: true)
        launch.receive(URL(string: "fieldnotes://nowhere")!)
        check(FieldNotesRootView(launch: launch), shows: ["This link leads nowhere", "fieldnotes://nowhere"])
    }

    @MainActor func testInsights() throws {
        check(InsightsView(store: try demoStore(), navigator: Navigator()), shows: ["Outings", "Time outside", "Activities"])
    }

    @MainActor func testSettingsTagsAndExport() throws {
        let store = try demoStore()
        check(SettingsView(store: store), shows: ["Appearance", "Remind me to write", "Reset the demo"])
        check(NavigationStack { TagsView(store: store) }.localDatabase(store.repository.database), shows: ["Solo", "Summit"])
        check(NavigationStack { ExportView(store: store) }, shows: ["Preview", "Share the journal", "# Field Notes"])
    }

    @MainActor func testEveryActivityHasAPage() throws {
        let store = try demoStore()
        for activity in Activity.allCases {
            let entry = try XCTUnwrap(store.rows.first { $0.entry.activity == activity }).entry
            let page = NavigationStack { EntryDetailView(store: store, navigator: Navigator(), id: entry.id) }
            check(page.localDatabase(store.repository.database), shows: [entry.title, entry.place])
        }
    }

    @MainActor func testEverySymbolIsKnown() {
        check(VStack {
            ForEach(Activity.allCases) { ActivityTile(activity: $0) }
            ForEach(Weather.allCases) { Label($0.name, systemImage: $0.symbolName) }
        }, shows: Weather.allCases.map(\.name))
    }

    @MainActor func testChineseInTheDark() {
        check(FieldNotesRootView(launch: FieldNotesLaunch(demo: true)), shows: ["日志", "统计", "徒步", "已置顶"], locale: "zh-Hans-CN", dark: true)
    }
}
