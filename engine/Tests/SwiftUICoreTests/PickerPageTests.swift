import Foundation
import SwiftUIHeadless
import Testing
@testable import _SwiftUICore

/// `.pickerStyle(.navigationLink)`: a row that opens a page with the options.
@MainActor @Suite struct PickerPageTests {
    private struct Screen: View {
        let log: (String) -> Void
        @State private var choice = "b"
        var body: some View {
            NavigationStack {
                Form {
                    Section {
                        if choice.isEmpty {
                            Text("none")
                        } else {
                            Picker("Letter", selection: $choice) {
                                ForEach(["a", "b", "c"], id: \.self) { letter in Text("option \(letter)").tag(letter) }
                            }
                            .pickerStyle(.navigationLink)
                            .frame(minHeight: 44)
                        }
                    } footer: { Text("footer") }
                }
            }
            .onChange(of: choice) { _, choice in log(choice) }
        }
    }

    @Test func anOptionIsChosenOnAPageOfItsOwn() {
        var log: [String] = []
        let host = TestHost(Screen { log.append($0) })
        #expect(host.texts.contains("option b") && !host.texts.contains("option c"))
        host.tap("Letter")
        host.advance(by: 1)
        #expect(["option a", "option b", "option c"].allSatisfy(host.texts.contains))
        host.tap("option c")
        host.advance(by: 1)
        #expect(log == ["c"])
        #expect(host.texts.contains("option c") && !host.texts.contains("option a"))
    }
}
