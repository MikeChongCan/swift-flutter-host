import Foundation
import Testing
@testable import FlutterBackend
import _SwiftUICore

extension SessionTests {
    @Test func singleButtonWithSymbolsKeepsItsExplicitTitleInsideAContextMenu() throws {
        let host = session(Button {} label: {
            HStack {
                Image(systemName: "speaker.fill")
                Text("Output")
                Image(systemName: "chevron.forward")
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Audio output")
        .accessibilityValue("Headphones")
        .contextMenu { Button("Mute") {} })
        defer { host.tearDown() }
        let batch = frame(host, 100)
        let button = try #require(batch.spoken.first { $0.value.label == "Audio output" })
        #expect(button.value.value == "Headphones")
        #expect(batch.buttons.contains(button.key))
        let menu = try #require(batch.spoken.first { $0.value.actions == ["showMenu "] })
        host.handle(.accessibilityAction, node: menu.key, a: 0)
        #expect(frame(host, 101).texts.values.contains("Mute"))
    }

    @Test func contextMenuKeepsAutomaticAndExplicitGroupingDistinct() throws {
        for combined in [false, true] {
            var selections: [String] = []
            let row = HStack {
                Button("Lower") { selections.append("lower") }
                    .buttonStyle(.plain).accessibilityIdentifier("lower")
                Button("Raise") { selections.append("raise") }
                    .buttonStyle(.plain).accessibilityIdentifier("raise")
            }
            .contextMenu { Button("Reset") {} }
            let host = session(VStack {
                if combined {
                    row.accessibilityElement(children: .combine)
                } else {
                    row
                }
            })
            defer { host.tearDown() }
            let batch = frame(host, 100)
            let menu = try #require(batch.spoken.first { $0.value.actions == ["showMenu "] })
            #expect(menu.value.children == (combined ? 3 : 0))
            for name in ["lower", "raise"] {
                let item = try #require(batch.spoken.first { $0.value.identifier == name })
                #expect(batch.buttons.contains(item.key))
                host.handle(.primary, node: item.key, a: 0)
            }
            #expect(selections == ["lower", "raise"])
            host.handle(.accessibilityAction, node: menu.key, a: 0)
            #expect(frame(host, 101).texts.values.contains("Reset"))
        }
    }

    @Test func menuNameAndValueTravelWithItsActivationTarget() throws {
        let host = session(VStack {
            Menu {
                Button("Landscape") {}
            } label: {
                HStack {
                    Text("Orientation")
                    Spacer()
                    Text("Portrait")
                }
            }
            .menuOrder(.fixed)
            .buttonStyle(.plain)
            .accessibilityLabel("Orientation")
            .accessibilityValue("Portrait")
        })
        defer { host.tearDown() }
        host.frame(time: 100, size: CGSize(width: 300, height: 600), pixelRatio: 2)
        let batch = Batch(host.takeBatch() ?? [])
        let named = batch.spoken.filter { $0.value.label == "Orientation" }
        #expect(named.count == 1)
        let (id, properties) = try #require(named.first)
        #expect(properties.value == "Portrait")
        #expect(batch.buttons.contains(id))
        host.handle(.primary, node: id, a: 0)
        host.frame(time: 101, size: CGSize(width: 300, height: 600), pixelRatio: 2)
        let opened = Batch(host.takeBatch() ?? [])
        #expect(opened.texts.values.contains("Landscape"))
    }
}
