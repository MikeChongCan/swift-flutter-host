import Foundation
import SwiftUIHeadless
import Testing
@testable import _SwiftUICore

@MainActor
struct FormLabeledRowTests {
    private struct Option: View {
        @State private var detail: String?

        var body: some View {
            NavigationStack {
                Form {
                    Section {
                        Button {
                            detail = detail == nil ? "Enabled" : nil
                        } label: {
                            LabeledContent {
                                if let detail { Text(detail) }
                            } label: {
                                Text("Lighting").foregroundStyle(.primary)
                            }
                        }
                    }
                }
                .navigationTitle("Controls")
            }
        }
    }

    @Test func aButtonKeepsItsLabelWhenAnOptionalValueDisappears() throws {
        let host = TestHost(Option(), size: CGSize(width: 390, height: 700), interfaceFamily: .phone)
        let initial = try #require(host.view(withText: "Lighting")).absoluteFrame
        #expect(initial.width > 0 && initial.height > 0)
        #expect(initial.minX >= 0 && initial.maxX <= 390)
        #expect(!host.texts.contains("Enabled"))
        host.tap("Lighting")
        let label = try #require(host.view(withText: "Lighting")).absoluteFrame
        let value = try #require(host.view(withText: "Enabled")).absoluteFrame
        #expect(label.minX == initial.minX)
        #expect(value.width > 0 && value.minX > label.maxX)
        host.tap("Lighting")
        #expect(!host.texts.contains("Enabled"))
        let final = try #require(host.view(withText: "Lighting")).absoluteFrame
        #expect(final == initial)
    }

    @Test func multipleChildrenStayInTheirOwnColumn() throws {
        let host = TestHost(Form {
            LabeledContent {
                Text("North")
                Text("South")
            } label: {
                Text("Routes")
            }
        }, size: CGSize(width: 390, height: 700), interfaceFamily: .phone)
        let label = try #require(host.view(withText: "Routes")).absoluteFrame
        let first = try #require(host.view(withText: "North")).absoluteFrame
        let second = try #require(host.view(withText: "South")).absoluteFrame
        #expect(label.width > 0 && first.width > 0 && second.width > 0)
        #expect(first.minX > label.maxX && second.minX > label.maxX)
        #expect(second.minY >= first.maxY)
    }
}
