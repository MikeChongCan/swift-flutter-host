import Foundation
import SwiftUIHeadless
import Testing
@testable import _SwiftUICore

@MainActor
@Suite(.serialized)
struct PhoneButtonTests {
    private func button(in host: TestHost) throws -> HeadlessView {
        try #require(host.allViews.first { if case .button = $0.content { return true }; return false })
    }

    private func face(in button: HeadlessView) throws -> ResolvedShape {
        try #require(button.children.compactMap { child -> ResolvedShape? in
            if case .shape(let face) = child.content { return face }
            return nil
        }.first)
    }

    @Test func paddingFollowsControlSizeAndLabel() throws {
        let sizes: [(ControlSize, CGSize)] = [
            (.mini, CGSize(width: 50, height: 20)), (.small, CGSize(width: 50, height: 20)),
            (.regular, CGSize(width: 54, height: 24)), (.large, CGSize(width: 70, height: 40)),
            (.extraLarge, CGSize(width: 70, height: 40))
        ]
        for (size, expected) in sizes {
            let host = TestHost(Button {} label: { Color.red.frame(width: 30, height: 10) }
                .buttonStyle(.bordered).controlSize(size), interfaceFamily: .phone)
            let target = try button(in: host)
            #expect(target.frame.size == expected)
            #expect(try face(in: target).pathSize == expected)
        }
    }

    @Test func circleCentersItsDiskBehindAWideLabel() throws {
        let host = TestHost(Button {} label: { Color.red.frame(width: 65, height: 12) }
            .buttonStyle(.borderedProminent).buttonBorderShape(.circle), interfaceFamily: .phone)
        let target = try button(in: host)
        let rect = CGRect(x: 0, y: 0, width: 79, height: 26)
        #expect(target.frame.size == rect.size)
        let disk = try face(in: target)
        let faceNode = try #require(target.children.first { if case .shape = $0.content { return true }; return false })
        #expect(faceNode.frame == rect)
        #expect(disk.path == Circle().path(in: rect))
        #expect(disk.fill == Color.blue.resolve(in: EnvironmentValues()))
    }

    @Test func desktopKeepsItsOwnBezelAndMetrics() throws {
        let host = TestHost(Button {} label: { Color.red.frame(width: 30, height: 10) }
            .buttonStyle(.bordered))
        let target = try button(in: host)
        #expect(target.frame.size == CGSize(width: 46, height: 22))
        #expect(target.children.count == 1)
    }

    @Test func disabledProminentIgnoresTintAndRoleAndCannotActivate() throws {
        var count = 0
        let host = TestHost(Button("Delete", role: .destructive) { count += 1 }
            .buttonStyle(.borderedProminent).tint(.green).disabled(true), interfaceFamily: .phone)
        let target = try button(in: host)
        guard case .button(let resolved) = target.content else { return }
        #expect(!resolved.isEnabled)
        let fill = try face(in: target).fill
        #expect(fill?.opacity == 0.16)
        host.tap("Delete")
        #expect(count == 0)
    }

    @Test(arguments: [ColorScheme.light, .dark])
    func borderedButtonColorsFollowTheDetentAndBackground(scheme: ColorScheme) throws {
        struct Panel: View {
            var body: some View {
                VStack {
                    Button("Bordered") {}.buttonStyle(.bordered)
                    Button("Tinted") {}.buttonStyle(.bordered).tint(.red)
                    Button("Prominent") {}.buttonStyle(.borderedProminent).tint(.green)
                }
            }
        }

        var environment = EnvironmentValues()
        environment.colorScheme = scheme
        let dark = scheme == .dark
        for (detent, custom) in [(PresentationDetent.medium, false), (.large, false), (.medium, true)] {
            let host = TestHost(Text("Page").sheet(isPresented: .constant(true)) {
                if custom {
                    Panel().presentationDetents([detent]).presentationBackground(Color.yellow)
                } else {
                    Panel().presentationDetents([detent])
                }
            }.environment(\.colorScheme, scheme), size: CGSize(width: 402, height: 874), interfaceFamily: .phone)
            host.finishAnimations()

            func fill(_ label: String) throws -> Color.Resolved {
                let button = try #require(host.allViews.first { view in
                    if case .button = view.content { return view.allDescendants.contains { $0.text == label } }
                    return false
                })
                let shape = try face(in: button)
                return try #require(shape.fill)
            }

            let glass = detent == .medium && !custom
            let lightFace = glass ? Color.rgb(1, 1, 1, 0.6) : Color.rgb(120 / 255, 120 / 255, 128 / 255, 0.16)
            let darkFace = glass ? Color.rgb(0, 0, 0, 0.5) : Color.rgb(118 / 255, 118 / 255, 128 / 255, 0.32)
            let normal = try fill("Bordered")
            let expected = dark ? darkFace : lightFace
            #expect(normal.red == expected.red && normal.blue == expected.blue)
            #expect(abs(normal.opacity - expected.opacity) < 0.001)

            let tinted = try fill("Tinted")
            let tint = Color.red.resolve(in: environment)
            let tintStrength: Float = dark && glass ? 0.375 : 1
            let tintOpacity: Float = dark ? (glass ? 0.4 : 0.25) : 0.18
            #expect(abs(tinted.red - tint.red * tintStrength) < 0.001)
            #expect(abs(tinted.blue - tint.blue * tintStrength) < 0.001)
            #expect(abs(tinted.opacity - tintOpacity) < 0.001)
            #expect(try fill("Prominent") == Color.green.resolve(in: environment))
        }
    }
}
