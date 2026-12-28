import Foundation
import SwiftUIHeadless
@testable import SwiftUIUIKit
import Testing
import _SwiftUICore

extension Shared {
    @MainActor @Suite(.enabled(if: Shared.canShowViews)) struct ServiceTests {
        /// What the services ask of a window's backend.
        @MainActor private final class Host {
            let window: TestHost
            var backend: HeadlessBackend { window.backend }
            init(width: CGFloat = 400) { window = TestHost(size: CGSize(width: width, height: 800)) { ViewGraph(rootView: Text("a"), backend: $0) } }
        }

        @Test func theTextGoesToThePasteboardAndBack() async {
            let host = Host()
            UIPasteboard.general.string = "hello"
            #expect(host.backend.pasteboard as? [String] == ["hello"])
            #expect(UIPasteboard.general.string == "hello")
            await Task.detached { UIPasteboard.general.string = "from another thread" }.value
            #expect(UIPasteboard.general.string == "from another thread")
            UIPasteboard.general.string = nil
            #expect(UIPasteboard.general.string == nil)
        }

        @Test func generatorsPlayTheFeedbackOfSwiftUI() {
            let host = Host()
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            UISelectionFeedbackGenerator().selectionChanged()
            #expect(host.backend.haptics.map(\.kind) == [.impact, .success, .error, .selection])
            #expect(host.backend.haptics.first == .impact(weight: .light))
            let impact = UIImpactFeedbackGenerator()
            #expect(Shared.notes { impact.prepare() } == ["UIFeedbackGenerator.prepare"])
            impact.impactOccurred(intensity: 0.4)
            #expect(host.backend.haptics.last == .impact(weight: .medium, intensity: 0.4))
        }

        @Test func linksOpenThroughTheWindow() throws {
            let host = Host(), link = try #require(URL(string: "https://example.com"))
            var results: [Bool] = []
            UIApplication.shared.open(link) { results.append($0) }
            #expect(host.backend.openedURLs == [link])
            let settings = try #require(URL(string: UIApplication.openSettingsURLString))
            #expect(Shared.notes { UIApplication.shared.open(settings) { results.append($0) } } == ["UIApplication.openSettingsURLString"])
            #expect(results == [true, false] && host.backend.openedURLs == [link])
        }

        @Test func withoutAWindowEachServiceIsReported() {
            #expect(Shared.notes { UIPasteboard.general.string = "a" } == ["UIPasteboard before the first window"])
            #expect(Shared.notes { UISelectionFeedbackGenerator().selectionChanged() } == ["UIFeedbackGenerator before the first window"])
        }

        @Test func aLargeWindowIsAPad() {
            #expect(UIDevice.current.userInterfaceIdiom == .phone)
            let host = Host(width: 700)
            #expect(UIDevice.current.userInterfaceIdiom == .pad)
            withExtendedLifetime(host) {}
            let narrow = Host(width: 400)
            #expect(UIDevice.current.userInterfaceIdiom == .phone)
            withExtendedLifetime(narrow) {}
        }

        @Test func theDeviceNamesItsRealSystem() {
            #if os(macOS)
            #expect(UIDevice.current.systemName == "macOS")
            #elseif os(Linux)
            #expect(UIDevice.current.systemName == "Linux")
            #endif
            #expect(UIDevice.current.systemVersion.split(separator: ".").first.flatMap { Int($0) } == ProcessInfo.processInfo.operatingSystemVersion.majorVersion)
        }

        @Test func aScreenReaderIsNotKnown() {
            var isOn = true
            #expect(Shared.notes { isOn = UIAccessibility.isVoiceOverRunning } == ["UIAccessibility.isVoiceOverRunning"])
            #expect(!isOn)
        }
    }
}
