import Foundation
import SwiftUIHeadless
import Testing
import _SwiftUICore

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
}
