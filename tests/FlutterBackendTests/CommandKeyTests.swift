import Foundation
import Testing
@testable import FlutterBackend
@testable import _SwiftUICore

private enum LocationKey: FocusedValueKey {
    typealias Value = String
}

private extension FocusedValues {
    var location: String? {
        get { self[LocationKey.self] }
        set { self[LocationKey.self] = newValue }
    }
}

private struct LocationMenu: Commands {
    @FocusedValue(\.location) private var location
    let visit: (String) -> Void

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Visit") { visit(location ?? "missing") }
                .keyboardShortcut("g")
                .disabled(location == nil)
        }
    }
}

extension SessionTests {
    @Test func sceneCommandsResolveTheCurrentFocusAndOnlyFireOnKeyDown() throws {
        let previous = AppRuntime.commands
        defer { AppRuntime.commands = previous }
        var visits: [String] = []
        AppRuntime.commands = [LocationMenu(visit: { visits.append($0) })]
        let host = session(Text("Home").focusable().focusedValue(\.location, "home"))
        defer { host.tearDown() }
        let initial = frame(host, 100)
        #expect(initial.keyInterest == true)
        let id = try #require(initial.focusable.keys.first)
        func key(_ node: Int32, _ phase: Double = 1) -> Bool {
            host.key(node: node, scalar: 103, modifiers: 8, phase: phase, characters: "g")
            return host.takeKeyAnswer()
        }
        #expect(!key(0))
        host.handle(.focusGained, node: id, a: 0)
        #expect(key(id))
        #expect(!key(id, 2))
        #expect(!key(id, 4))
        host.handle(.focusLost, node: id, a: 0)
        #expect(!key(0))
        #expect(visits == ["home"])
    }

    @Test func aControlOverridesTheSceneAndAnAlertBlocksIt() {
        let previous = AppRuntime.commands
        defer { AppRuntime.commands = previous }
        var log: [String] = []
        AppRuntime.commands = [CommandMenu("Tools") {
            Menu("More") {
                Button("Go") { log.append("scene") }.keyboardShortcut("g")
            }
        }]
        func press(_ host: Session) -> Bool {
            _ = frame(host, 100)
            host.key(node: 0, scalar: 103, modifiers: 8, phase: 1, characters: "g")
            return host.takeKeyAnswer()
        }
        let button = session(Button("Go") { log.append("button") }.keyboardShortcut("g"))
        let plain = session(Text("Other"))
        let alert = session(Text("Other").alert("Stop", isPresented: .constant(true)) { Button("OK") {} })
        defer { button.tearDown(); plain.tearDown(); alert.tearDown() }
        #expect(press(button))
        #expect(press(plain))
        #expect(!press(alert))
        #expect(log == ["button", "scene"])
    }

    @Test func modifiersAloneNotifyObserversAndReleaseOnDeactivation() {
        var changes: [EventModifiers] = []
        let host = session(Text("Hold").onModifierKeysChanged(mask: [.command, .shift], initial: false) {
            _, flags in changes.append(flags)
        })
        defer { host.tearDown() }
        let initial = frame(host, 100)
        #expect(initial.keyInterest == true)
        #expect(initial.reports.isEmpty)
        for bits in [8.0, 12, 13, 8, 0, 1] {
            host.key(node: 0, scalar: -1, modifiers: bits, phase: 1, characters: "")
            #expect(!host.takeKeyAnswer())
        }
        host.setPhase(.inactive)
        #expect(changes == [.command, [.command, .shift], .command, [], .shift, []])
    }
}
