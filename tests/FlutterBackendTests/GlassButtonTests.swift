import Foundation
import Testing
@testable import FlutterBackend
import _SwiftUICore

extension SessionTests {
    @Test func reducedTransparencyIsScopedToTheRequestedGlassAndMaterial() {
        let host = session(VStack {
            Button("First") {}.buttonStyle(.glass)
            VStack {
                Text("Second").glassEffect(.clear)
                Circle().fill(Material.regular).frame(width: 32, height: 32)
            }.environment(\.accessibilityReduceTransparency, true)
        })
        defer { host.tearDown() }
        let batch = frame(host, 100)
        #expect(batch.glassSurfaces.count == 3)
        #expect(batch.glassSurfaces.filter { $0.flags & 16 != 0 }.count == 2)
        #expect(batch.glassSurfaces.contains { $0.flags & 16 == 0 && $0.flags & 4 != 0 })
        #expect(batch.reports.isEmpty)
    }

    @Test func glassButtonsDrawAndReceiveTaps() throws {
        let pair = session(VStack {
            Button("Save") {}.buttonStyle(.glass)
            Button("Save") {}.buttonStyle(.glassProminent)
        })
        let controls = frame(pair, 100)
        #expect(controls.texts.values.filter { $0 == "Save" }.count == 2)
        #expect(controls.buttons.count == 2)
        #expect(controls.glassSurfaces.count == 2)
        #expect(controls.glassSurfaces.allSatisfy { $0.variant == 0 && $0.flags & 4 != 0 })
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

    @Test func glassIdentityMovesTheReplacingSurfaceFromItsPreviousBounds() throws {
        struct Replacement: View {
            @Namespace private var space
            @State private var wide = false
            var body: some View {
                VStack {
                    GlassEffectContainer {
                        if wide {
                            Color.clear.frame(width: 160, height: 44)
                                .glassEffect().glassEffectID("control", in: space)
                        } else {
                            Color.clear.frame(width: 60, height: 44)
                                .glassEffect().glassEffectID("control", in: space)
                        }
                    }
                    Button("Change") { withAnimation(.linear(duration: 1)) { wide.toggle() } }
                }
            }
        }
        let host = session(Replacement())
        defer { host.tearDown() }
        let initial = frame(host, 100)
        let button = try #require(initial.buttons.first)
        let old = try #require(initial.kinds.first { $0.value == .glassSurface }?.key)
        #expect(initial.frames[old]?.width == 60)
        host.handle(.primary, node: button, a: 0)
        let start = frame(host, 101)
        let new = try #require(start.kinds.first { $0.value == .glassSurface }?.key)
        #expect(new != old)
        #expect(start.frames[new]?.width == 60)
        let size = try #require(frame(host, 101.5).frames[new])
        #expect(abs(size.width - 110) < 1)
        #expect(frame(host, 102).frames[new]?.width == 160)
    }

    @Test func glassButtonsRespectRoleAndDisableInteraction() throws {
        var count = 0
        let host = session(Button("Remove", role: .destructive) { count += 1 }
            .buttonStyle(.glassProminent).disabled(true))
        defer { host.tearDown() }
        let result = frame(host, 100)
        #expect(result.opacities.contains(0.5))
        #expect(result.glassSurfaces.count == 1)
        #expect(result.glassSurfaces.first.map { $0.flags & 4 } == 0)
        #expect(result.shapes.contains { ($0.fill ?? 0) & 0x00ff0000 == 0x00ff0000 && ($0.fill ?? 0) & 0x000000ff < 100 })
        let id = try #require(result.buttons.first)
        host.handle(.pressed, node: id, a: 1)
        host.handle(.primary, node: id, a: 0)
        #expect(!frame(host, 101).opacities.contains(0.76))
        #expect(count == 0)
    }
}
