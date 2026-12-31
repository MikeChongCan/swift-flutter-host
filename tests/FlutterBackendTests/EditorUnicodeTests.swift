import CHost
import Testing
@testable import FlutterBackend
import _SwiftUICore

extension SessionTests {
    @Test(arguments: [false, true], [0, 50 * 1_024])
    func canonicallyEquivalentEditorEditKeepsScalarsAndUTF16Selection(decomposed: Bool, padding: Int) throws {
        struct Draft: Equatable { var text: String }

        struct Editor: View {
            @State private var text: String
            @State private var draft: Draft
            @State private var selection: TextSelection?
            let usesProjection: Bool

            init(_ initial: String, usesProjection: Bool) {
                _text = State(wrappedValue: initial)
                _draft = State(wrappedValue: Draft(text: initial))
                self.usesProjection = usesProjection
            }

            var body: some View { TextEditor(text: usesProjection ? $draft.text : $text, selection: $selection) }
        }

        let prefix = String(repeating: "x", count: padding) + "Route 🧭 "
        let oldAccent = decomposed ? "e\u{0301}" : "é"
        let newAccent = decomposed ? "é" : "e\u{0301}"
        let initial = prefix + oldAccent + " 🪁 finish"
        let typed = prefix + newAccent + " 🪁 finish"
        let start = prefix.utf16.count + newAccent.utf16.count + 1
        let end = start + "🪁".utf16.count
        #expect(initial == typed)
        #expect(initial.utf8.count != typed.utf8.count)

        let host = session(Editor(initial, usesProjection: padding > 0))
        let previous = Session.current
        Session.current = host
        defer {
            Session.current = previous
            host.tearDown()
        }
        let id = try #require(frame(host, 100).fields.first)
        let focused = Calls.run(session: host.id) { host.handle(.focusGained, node: id, a: 0) }.pointee
        #expect(focused.flags & UInt32(SF_HAS_TEXT) != 0)
        #expect(focused.text_length == Int32(initial.utf8.count))

        var bytes = Array(typed.utf8)
        let edited = bytes.withUnsafeBufferPointer { input in
            sf_edit(host.id, id, 1, input.baseAddress, Int32(input.count), Int32(start), Int32(end), 0).pointee
        }
        bytes.withUnsafeMutableBufferPointer { $0.update(repeating: 0) }
        #expect(edited.flags & UInt32(SF_HAS_TEXT) == 0, "The binding should accept the input without replying with a replacement")
        let kept = try #require(host.backend.node(id)?.actions.currentText?())
        let keepsBytes = kept.text.utf8.elementsEqual(typed.utf8)
        #expect(keepsBytes, "The Swift binding should own the committed bytes once the caller reuses its buffer")
        #expect(kept.selection == start..<end)

        let unfocused = Calls.run(session: host.id) { host.handle(.focusLost, node: id, a: 0) }.pointee
        #expect(unfocused.flags & UInt32(SF_HAS_TEXT) != 0)
        let echo = UnsafeBufferPointer(start: unfocused.text, count: Int(unfocused.text_length))
        let echoesBytes = echo.elementsEqual(typed.utf8)
        #expect(echoesBytes, "Leaving the editor should echo the same exact text")
        #expect(unfocused.selection_start == Int32(start))
        #expect(unfocused.selection_end == Int32(end))
    }

    @Test func ordinaryStateWritesKeepTheirEquatableCutoff() throws {
        struct Counter: Equatable {
            var count = 0
            var metadata: [Int] = []

            static func == (lhs: Self, rhs: Self) -> Bool { lhs.count == rhs.count }
        }

        struct Sample: View {
            @State private var counter = Counter()
            @State private var taps = 0

            var body: some View {
                VStack {
                    Text(verbatim: "Metadata \(counter.metadata.count), taps \(taps)")
                    Button("Update") {
                        counter.metadata.append(1)
                        taps += 1
                    }
                }
            }
        }

        let host = session(Sample())
        defer { host.tearDown() }
        let initial = frame(host, 100)
        #expect(initial.texts.values.contains("Metadata 0, taps 0"))
        let button = try #require(initial.buttons.first)
        host.handle(.primary, node: button, a: 0)
        let updated = frame(host, 101)
        #expect(updated.texts.values.contains("Metadata 0, taps 1"))
    }
}
