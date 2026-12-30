import Foundation
@testable import SwiftUIUIKit
import Testing

@MainActor
struct KeyboardFrameTests {
    @MainActor private final class Frames { var values: [CGRect] = [] }

    @Test func changesUseWindowPointsAndOnlyTheAffectedScreen() {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 600))
        let other = UIWindow(frame: window.frame)
        let screen = window.screen
        #expect(screen === window.screen)
        let changes = Frames()
        let observer = NotificationCenter.default.addObserver(
            forName: UIResponder.keyboardWillChangeFrameNotification,
            object: screen, queue: nil
        ) { event in
            guard let start = event.userInfo?[UIResponder.keyboardFrameBeginUserInfoKey] as? CGRect,
                  let end = event.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
            MainActor.assumeIsolated { changes.values.append(contentsOf: [start, end]) }
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        window.updateKeyboard(bottom: 0)
        other.updateKeyboard(bottom: 80)
        window.updateKeyboard(bottom: 180)
        window.updateKeyboard(bottom: 180)
        window.frame = CGRect(x: 0, y: 0, width: 360, height: 700)
        window.updateKeyboard(bottom: 200)
        window.updateKeyboard(bottom: 0)
        window.updateKeyboard(bottom: 0)
        #expect(screen.bounds == window.bounds)
        let first = CGRect(x: 0, y: 420, width: 320, height: 180)
        let second = CGRect(x: 0, y: 500, width: 360, height: 200)
        let frames = changes.values
        #expect(frames == [CGRect(x: 0, y: 600, width: 320, height: 0), first,
                           first, second, second, CGRect(x: 0, y: 700, width: 360, height: 0)])
    }
}
