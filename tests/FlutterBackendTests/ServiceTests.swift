import CHost
import Foundation
import SwiftUIUIKit
import Testing
@testable import FlutterBackend
import _SwiftUICore

@MainActor private final class NoText: TextMeasuring {
    func measure(_ text: [UInt8], width: CGFloat) -> TextSize? { TextSize(width: 100, height: 20, firstBaseline: 15, lineHeight: 20) }
}

/// Pasteboard, links, haptics and announcements. What reaches Dart is read as Dart does.
@Suite(.serialized) @MainActor struct ServiceTests {
    /// A session with a system that only remembers.
    @MainActor private final class Host {
        var text: String?, opened: [String] = [], answer = SystemServices.Answer.done, unsupported: [String] = []
        private(set) var session: Session!
        var backend: FlutterBackend { session.backend }

        init(_ view: some View = Text("a"), isNative: Bool = false) {
            session = Session(id: 3, measurer: NoText(), size: CGSize(width: 300, height: 600), pixelRatio: 2, time: 100, phase: .active) {
                ViewGraph(rootView: view, backend: $0)
            }
            backend.unsupported = { [unowned self] name, _, _ in unsupported.append(name) }
            if !isNative {
                backend.system = SystemServices(
                    open: { [unowned self] url, completion in
                        opened.append(url.absoluteString)
                        completion(answer)
                    },
                    writeText: { [unowned self] in
                        if answer == .done { text = $0 }
                        return answer
                    },
                    readText: { [unowned self] in answer == .done ? (text == nil ? .failed : .done, text ?? "") : (answer, "") },
                    hasAppSettings: true, hasNotificationHaptics: true)
            }
            _ = frame()
        }

        func frame() -> Batch {
            session.frame(time: 100, size: CGSize(width: 300, height: 600), pixelRatio: 2)
            return Batch(session.takeBatch() ?? [])
        }

        /// What comes with the answer to a call that needs no step.
        func services() -> [DartService] { Batch(session.takeBatch() ?? []).services }
    }

    @Test func textGoesToThePasteboardAndIsThereAtOnce() {
        let host = Host()
        for text in ["héllo \u{1F44B}", ""] {
            UIPasteboard.general.string = text
            #expect(UIPasteboard.general.string == text)
        }
        UIPasteboard.general.string = nil
        #expect(host.text == nil && UIPasteboard.general.string == nil)
        host.backend.writeToPasteboard(["a", URL(string: "https://example.com")!, AttributedString("b")])
        #expect(host.text == "a\nhttps://example.com\nb")
        #expect(host.backend.readPasteboard().count == 1)
        #expect(host.unsupported.isEmpty)
    }

    @Test func whatIsNoTextStaysOutOfThePasteboardAndIsReported() {
        let host = Host()
        host.text = "old"
        host.backend.writeToPasteboard([7])
        #expect(host.text == "old" && host.unsupported == ["pasteboard, write anything but text"])
    }

    @Test func aLinkTellsWhetherItWasOpened() throws {
        let host = Host(), link = try #require(URL(string: "https://example.com/a?b=c%20d"))
        var results: [Bool] = []
        UIApplication.shared.open(link) { results.append($0) }
        host.answer = .failed
        UIApplication.shared.open(link) { results.append($0) }
        #expect(results == [true, false] && host.opened == [link.absoluteString, link.absoluteString])
        #expect(host.unsupported.isEmpty, "that no app wants a link is not missing")
        host.answer = .done
        UIApplication.shared.open(try #require(URL(string: UIApplication.openSettingsURLString))) { results.append($0) }
        #expect(results.last == true && host.opened.last == "app-settings:")
    }

    @Test func filesAndDrivesAreNotOpened() throws {
        let host = Host()
        var results: [Bool] = []
        for link in ["file:///c:/a.exe", "C:/a.exe", "a.exe"] { host.backend.openURL(try #require(URL(string: link))) { results.append($0) } }
        #expect(results == [false, false, false] && host.opened.isEmpty)
        #expect(host.unsupported == ["openURL of a file"])
    }

    private struct Links: View {
        @Environment(\.openURL) var openURL
        var body: some View { Button("open") { openURL(URL(string: "https://example.com")!) }.buttonStyle(.plain) }
    }

    @Test func aViewOpensLinksAlsoBehindAnActionOfTheApp() throws {
        let other = URL(string: "https://example.org")!
        for (result, expected) in [(nil, ["https://example.com"]), (.systemAction, ["https://example.com"]), (.systemAction(other), ["https://example.org"]), (.handled, [])]
            as [(OpenURLAction.Result?, [String])] {
            let host = result.map { result in Host(Links().environment(\.openURL, OpenURLAction { _ in result })) } ?? Host(Links())
            let button = try #require((1..<20).first { host.backend.node($0)?.actions.primary != nil })
            host.session.handle(.primary, node: button, a: 0)
            #expect(host.opened == expected)
        }
    }

    @Test func generatorsAndAnnouncementsReachDartWithoutAStep() {
        let host = Host()
        #expect(!host.session.mustWake)
        for style in [UIImpactFeedbackGenerator.FeedbackStyle.light, .medium, .heavy, .soft, .rigid] { UIImpactFeedbackGenerator(style: style).impactOccurred() }
        for type in [UINotificationFeedbackGenerator.FeedbackType.success, .warning, .error] { UINotificationFeedbackGenerator().notificationOccurred(type) }
        UISelectionFeedbackGenerator().selectionChanged()
        host.backend.announce("saved")
        #expect(host.session.mustWake, "a timer on Windows runs outside of a call from Dart")
        let haptics: [DartService.Haptic] = [.light, .medium, .heavy, .light, .heavy, .success, .warning, .error, .selection]
        #expect(host.services() == haptics.map { .haptic($0) } + [.announcement("saved")])
        #expect(host.services().isEmpty && host.unsupported.isEmpty)
    }

    @Test func hapticsAreThoseOfIOS() {
        let host = Host()
        for silent in [SensoryFeedback.increase, .decrease, .start, .stop, .levelChange] { host.backend.performHapticFeedback(silent) }
        #expect(host.services().isEmpty && host.unsupported.isEmpty, "iOS plays nothing for them")
        host.backend.system.hasNotificationHaptics = false
        host.backend.performHapticFeedback(.error)
        #expect(host.services() == [.haptic(.heavy)], "Flutter plays nothing for an error before Android 11")
        host.backend.performHapticFeedback(.impact(weight: .light, intensity: 0.3))
        #expect(host.services() == [.haptic(.light)] && host.unsupported == ["sensoryFeedback: intensity"])
    }

    /// On this system there is no service of the host: nothing works without a word.
    @Test(.enabled(if: hostHasNoServices())) func aSystemWithoutServicesIsReported() throws {
        let host = Host(isNative: true)
        var result: Bool?
        UIPasteboard.general.string = "a"
        #expect(UIPasteboard.general.string == nil)
        host.backend.openURL(try #require(URL(string: "https://example.com"))) { result = $0 }
        #expect(result == false && host.unsupported == ["pasteboard, write", "pasteboard, read", "openURL"])
    }
}

private func hostHasNoServices() -> Bool {
    #if os(Android) || os(Windows)
    false
    #else
    true
    #endif
}
