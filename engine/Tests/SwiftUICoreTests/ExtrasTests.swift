import Foundation
import Combine
import Testing
@testable import _SwiftUICore
import SwiftUIHeadless

@MainActor
@Suite(.serialized)
struct ExtrasTests {
    init() { Counter.reset() }

    @Test func timelineUpdatesAtTheScheduleOwnDates() {
        struct Steps: TimelineSchedule {
            let dates: [Date]
            func entries(from startDate: Date, mode: TimelineScheduleMode) -> [Date] { [startDate] + dates }
        }
        let start = Date()
        let host = TestHost(TimelineView(Steps(dates: [start.addingTimeInterval(0.1)])) { context in
            Text(context.date > start.addingTimeInterval(0.05) ? "later" : "now")
        })
        #expect(host.texts.contains("now"))
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        host.flush()
        #expect(host.texts.contains("later"))
    }

    @Test func timelineReplansWhenTheScheduleChanges() {
        struct Steps: TimelineSchedule {
            let dates: [Date]
            func entries(from startDate: Date, mode: TimelineScheduleMode) -> [Date] { [startDate] + dates }
        }
        // A relative time after a new sync: the first schedule's next date is far off, the new one's is close.
        struct Synced: View {
            let start: Date
            @State var next: Date
            var body: some View {
                VStack {
                    Button("Sync") { next = Date().addingTimeInterval(0.1) }
                    TimelineView(Steps(dates: [next])) { context in
                        Text(context.date > start.addingTimeInterval(0.05) ? "later" : "now")
                    }
                }
            }
        }
        let start = Date()
        let host = TestHost(Synced(start: start, next: start.addingTimeInterval(60)))
        #expect(host.texts.contains("now"))
        host.tap("Sync")
        host.flush()
        #expect(host.texts.contains("now"))
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        host.flush()
        #expect(host.texts.contains("later"))
    }

    @Test func canvasRecordsDrawing() {
        let host = TestHost(Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.red))
            context.stroke(Path(ellipseIn: CGRect(x: 0, y: 0, width: 10, height: 10)), with: .color(.blue), lineWidth: 2)
        }.frame(width: 50, height: 50))
        let canvas = host.allViews.first { if case .drawing = $0.content { return true }; return false }
        guard case .drawing(let commands)? = canvas?.content else { Issue.record("no canvas"); return }
        #expect(commands.count == 2)
    }

    @Test func canvasCopiesShareCommandsButKeepTheirOwnState() throws {
        let host = TestHost(Canvas { context, size in
            var copy = context
            copy.translateBy(x: 40, y: 20)
            copy.scaleBy(x: 2, y: 1)
            copy.clip(to: Path(CGRect(x: 0, y: 0, width: 20, height: 20)))
            copy.translateBy(x: 10, y: 0)
            #expect(copy.clipBoundingRect == CGRect(x: -10, y: 0, width: 20, height: 20))
            copy.opacity = 0.5
            copy.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.blue), style: FillStyle(eoFill: true))
            copy.drawLayer { child in
                #expect(child.opacity == 1)
                child.draw(Text("Inside"), at: .zero)
            }
            context.draw(Image(systemName: "heart"), in: CGRect(x: 10, y: 10, width: 30, height: 20))
        }.frame(width: 300, height: 160))
        let drawing = try #require(host.allViews.first { if case .drawing = $0.content { return true }; return false })
        guard case .drawing(let commands) = drawing.content, commands.count == 5,
              case .state(let clipped) = commands[0], case .fill(let path, _) = commands[1],
              case .layer(let layer) = commands[2], case .state(let restored) = commands[3],
              case .image(_, let rect) = commands[4] else { Issue.record("unexpected drawing"); return }
        #expect(clipped.clips.first?.path.boundingRect == CGRect(x: 40, y: 20, width: 40, height: 20))
        #expect(clipped.transform.tx == 60)
        #expect(clipped.opacity == 0.5)
        #expect(path._usesEvenOddFill)
        #expect(layer.count == 2)
        #expect(restored == DrawingState())
        #expect(rect == CGRect(x: 10, y: 10, width: 30, height: 20))
    }

    @Test func canvasRedrawsOnResizeButNotOnMovement() {
        let host = TestHost(Canvas { context, size in
            Counter.hit("draw")
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.green))
        }.frame(height: 50), size: CGSize(width: 100, height: 200))
        let initial = Counter["draw"]
        #expect(initial > 0)
        host.graph.setProposedSize(ProposedViewSize(width: 100, height: 400))
        host.flush()
        #expect(Counter["draw"] == initial)
        host.graph.setProposedSize(ProposedViewSize(width: 150, height: 400))
        host.flush()
        #expect(Counter["draw"] == initial + 1)
    }

    @Test func timelineDatesKeepTheirPhaseAndPausedAnimationsHaveNoEntries() {
        let start = Date(timeIntervalSinceReferenceDate: 20)
        let periodic = PeriodicTimelineSchedule(from: start, by: 2)
        let dates = periodic.entries(from: start.addingTimeInterval(5), mode: .normal)
        #expect(Array(dates.prefix(3)) == [24, 26, 28].map { Date(timeIntervalSinceReferenceDate: $0) })
        let minute = EveryMinuteTimelineSchedule().entries(from: start, mode: .normal)
        #expect(minute.first(where: { _ in true }) == Date(timeIntervalSinceReferenceDate: 0))
        let paused = AnimationTimelineSchedule(paused: true)
        #expect(paused.entries(from: start, mode: .normal).first(where: { _ in true }) == nil)
        #expect(AnimationTimelineSchedule().entries(from: start, mode: .lowFrequency).first(where: { _ in true }) == nil)
    }

    @Test func periodicDatesExtendBackFromAFutureAnchor() {
        let anchor = Date(timeIntervalSinceReferenceDate: 2)
        let schedule = PeriodicTimelineSchedule(from: anchor, by: 0.5)
        for offset in [0.0, 0.01] {
            let dates = schedule.entries(from: Date(timeIntervalSinceReferenceDate: offset), mode: .normal)
            let first = offset == 0 ? 0.0 : 0.5
            #expect(dates.prefix(4).map(\.timeIntervalSinceReferenceDate) == [first, first + 0.5, first + 1, first + 1.5])
        }
    }

    @Test func timelineOnlyInvalidatesItsOwnCanvasAtExplicitDates() {
        let start = Date().addingTimeInterval(-1)
        let host = TestHost(VStack {
            Canvas { _, _ in Counter.hit("rest") }
            TimelineView(.explicit([start, Date().addingTimeInterval(0.1)])) { context in
                Canvas { canvas, size in
                    Counter.hit("moving")
                    canvas.fill(Path(CGRect(origin: .zero, size: size)), with: .color(context.date == start ? .red : .blue))
                }
            }
        }, interfaceFamily: .phone)
        let rest = Counter["rest"], moving = Counter["moving"]
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        host.flush()
        #expect(Counter["rest"] == rest)
        #expect(Counter["moving"] == moving + 1)
        host.flush()
        #expect(Counter["moving"] == moving + 1)
    }

    @Test func tableRendersHeadersAndRows() {
        struct Person: Identifiable { let id: Int; let name: String; let age: Int }
        let people = [Person(id: 1, name: "Ada", age: 36), Person(id: 2, name: "Alan", age: 41)]
        let host = TestHost(Table(people) {
            TableColumn("Name", value: \.name)
            TableColumn("Age") { Text("\($0.age)") }
        })
        for text in ["Name", "Age", "Ada", "Alan", "36", "41"] { #expect(host.texts.contains(text)) }
        let ada = host.view(withText: "Ada")!.absoluteFrame
        let age = host.view(withText: "36")!.absoluteFrame
        #expect(abs(ada.midY - age.midY) < 1) // same row
        #expect(age.minX > ada.maxX) // later column
    }

    @Test func safeAreaInsetStacksBar() {
        let host = TestHost(Color.red.safeAreaInset(edge: .bottom) { Text("Bar") }, size: CGSize(width: 200, height: 200))
        let bar = host.view(withText: "Bar")!.absoluteFrame
        #expect(bar.maxY == 200)
    }

    @Test func onReceiveDeliversPublisherValues() {
        let subject = PassthroughSubject<Int, Never>()
        struct Screen: View {
            let subject: PassthroughSubject<Int, Never>
            @State var last = 0
            var body: some View {
                Text("last \(last)").onReceive(subject) { last = $0 }
            }
        }
        let host = TestHost(Screen(subject: subject))
        subject.send(42)
        host.flush()
        #expect(host.texts == ["last 42"])
    }

    @Test func equatableSkipsBodyWhenEqual() {
        struct Leaf: View, Equatable {
            let value: Int
            let ignored: () -> Void
            nonisolated static func == (lhs: Leaf, rhs: Leaf) -> Bool { lhs.value == rhs.value }
            var body: some View {
                let _ = Counter.hit("EquatableLeaf")
                Text("v \(value)")
            }
        }
        struct Parent: View {
            @State var tick = 0
            var body: some View {
                VStack {
                    Button("tick \(tick)") { tick += 1 }
                    Leaf(value: 1, ignored: { _ = tick }).equatable()
                }
            }
        }
        let host = TestHost(Parent())
        Counter.reset()
        host.tap("tick 0")
        #expect(Counter["EquatableLeaf"] == 0) // closure changed, but == says equal
    }

    @Test func appStoragePersistsAndObserves() {
        let suite = "SwiftUITests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        struct Screen: View {
            @AppStorage("count", store: UserDefaults(suiteName: ExtrasSuite.name)) var count = 0
            var body: some View { Button("count \(count)") { count += 1 } }
        }
        ExtrasSuite.name = suite
        let host = TestHost(Screen())
        host.tap("count 0")
        #expect(host.texts == ["count 1"])
        #expect(defaults.integer(forKey: "count") == 1)
        #if canImport(ObjectiveC)
        // The mounted view and writer use different objects for the same suite.
        defaults.set(9, forKey: "count")
        host.flush()
        #expect(host.texts == ["count 9"])
        #endif
        defaults.removePersistentDomain(forName: suite)
    }

    @Test func outlineGroupAndControlGroup() {
        struct Node: Identifiable { let id: String; var children: [Node]? }
        let tree = [Node(id: "root", children: [Node(id: "leaf", children: nil)])]
        let host = TestHost(VStack {
            OutlineGroup(tree, children: \.children) { Text($0.id) }
            ControlGroup {
                Button("A") {}
                Button("B") {}
            }
        })
        #expect(host.texts.contains("root"))
        #expect(!host.texts.contains("leaf")) // collapsed
        host.tap("root")
        host.finishAnimations()
        #expect(host.texts.contains("leaf"))
        #expect(host.texts.contains("A") && host.texts.contains("B"))
    }
}

@MainActor
enum ExtrasSuite {
    static var name = ""
}

extension ExtrasTests {
    @Test func optionalStorageDistinguishesMissingValuesAndRemovesKeys() throws {
        enum Mode: String { case day }
        enum Level: Int { case low }
        let name = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        func check<T: Equatable>(_ storage: AppStorage<T?>, _ value: T) {
            #expect(storage.wrappedValue == nil)
            storage.projectedValue.wrappedValue = value
            #expect(storage.wrappedValue == value)
            storage.wrappedValue = nil
            #expect(defaults.object(forKey: storage.key) == nil)
        }
        check(AppStorage<Bool?>("flag", store: defaults), false)
        check(AppStorage<Int?>("count", store: defaults), 0)
        check(AppStorage<Double?>("scale", store: defaults), 1.75)
        check(AppStorage<String?>("title", store: defaults), "")
        check(AppStorage<Data?>("bytes", store: defaults), Data([5, 6]))
        check(AppStorage<URL?>("file", store: defaults), FileManager.default.temporaryDirectory.appendingPathComponent("item"))
        let date = Date(timeIntervalSinceReferenceDate: 50)
        check(AppStorage<Date?>("time", store: defaults), date)
        check(AppStorage<Mode?>("mode", store: defaults), .day)
        check(AppStorage<Level?>("level", store: defaults), .low)
        defaults.set("other", forKey: "mode")
        #expect(AppStorage<Mode?>("mode", store: defaults).wrappedValue == nil)
        let required = AppStorage(wrappedValue: date, "time", store: defaults)
        #expect(required.wrappedValue == date)
        required.wrappedValue = date.addingTimeInterval(5)
        #expect(defaults.object(forKey: "time") as? Date == date.addingTimeInterval(5))
    }
}
