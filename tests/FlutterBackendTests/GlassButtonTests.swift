import Foundation
import Testing
@testable import FlutterBackend
import _SwiftUICore

extension SessionTests {
    @Test func glassButtonsDrawAndReceiveTaps() throws {
        let pair = session(VStack {
            Button("Save") {}.buttonStyle(.glass)
            Button("Save") {}.buttonStyle(.glassProminent)
        })
        let controls = frame(pair, 100)
        #expect(controls.texts.values.filter { $0 == "Save" }.count == 2)
        #expect(controls.buttons.count == 2)
        #expect(controls.reports.isEmpty)
        pair.tearDown()

        for prominent in [false, true] {
            var count = 0
            let button = Button("Save") { count += 1 }
            let color = Color(.sRGB, red: 0, green: 0.2, blue: 0.4)
            let host = prominent ? session(button.buttonStyle(.glassProminent).tint(color))
                                 : session(button.buttonStyle(.glass).tint(color))
            defer { host.tearDown() }
            let result = frame(host, 100)
            #expect(result.reports.isEmpty)
            let id = try #require(result.buttons.first)
            #expect(result.frames[id]?.height == 40)
            #expect(result.textColors["Save"] == (prominent ? 0xffff_ffff : 0xff00_0000))
            let saturated = result.shapes.contains {
                guard let fill = $0.fill else { return false }
                return (fill & 0x00ff_ffff) == 0x003366 && (fill >> 24) > 200 && $0.elements > 8
            }
            #expect(saturated == prominent)
            host.handle(.pressed, node: id, a: 1)
            #expect(frame(host, 101).opacities.contains(0.76))
            host.handle(.pressed, node: id, a: 0)
            host.handle(.primary, node: id, a: 0)
            #expect(count == 1)
        }
    }

    @Test func glassButtonsRespectRoleAndDisableInteraction() throws {
        var count = 0
        let host = session(Button("Remove", role: .destructive) { count += 1 }
            .buttonStyle(.glassProminent).disabled(true))
        defer { host.tearDown() }
        let result = frame(host, 100)
        #expect(result.opacities.contains(0.5))
        #expect(result.shapes.contains { ($0.fill ?? 0) & 0x00ff0000 == 0x00ff0000 && ($0.fill ?? 0) & 0x000000ff < 100 })
        let id = try #require(result.buttons.first)
        host.handle(.pressed, node: id, a: 1)
        host.handle(.primary, node: id, a: 0)
        #expect(!frame(host, 101).opacities.contains(0.76))
        #expect(count == 0)
    }
}
