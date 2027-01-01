import FlutterBackend
import Foundation
import Observation
import SwiftUI

struct GroupDraft: Codable, Equatable {
    var name: String
    var guests: Int
}

struct Quote: Decodable {
    let guests: Int
    let dollars: Int
}

struct Decision: Encodable {
    let saved: GroupDraft?
}

typealias EditorChannel = ScreenChannel<Quote, GroupDraft, Decision>

@MainActor @Observable final class Estimate {
    var quote: Quote?
}

@_cdecl("swift_screen_attach")
public func attachScreen(_ info: UnsafeRawPointer, _ bytes: UnsafePointer<UInt8>, _ count: Int32) -> UnsafeRawPointer? {
    attachSwiftScreen(info, bytes, count) { (draft: GroupDraft, channel: EditorChannel) in
        let estimate = Estimate()
        channel.onUpdate { estimate.quote = $0 }
        return Editor(draft: draft, estimate: estimate, channel: channel)
    }
}

struct Editor: View {
    @State var draft: GroupDraft
    let estimate: Estimate
    let channel: EditorChannel

    @Environment(\.locale) private var locale
    private var zh: Bool { locale.identifier.hasPrefix("zh") }
    private var name: String { draft.name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Form {
                Section(zh ? "团体" : "Group") {
                    TextField(zh ? "团体名称" : "Group name", text: Binding(
                        get: { draft.name },
                        set: { if $0.utf8.count <= 256 { draft.name = $0 } }
                    ))
                        .accessibilityIdentifier("group-name")
                    Stepper(zh ? "人数 \(draft.guests)" : "Guests  \(draft.guests)", value: $draft.guests, in: 1...8)
                }
                Section(zh ? "预估费用" : "Estimated cost") {
                    if let quote = estimate.quote, quote.guests == draft.guests {
                        Text(zh ? "共 \(quote.dollars) 美元" : "$\(quote.dollars) total")
                            .font(.title2.bold())
                    } else {
                        Text(zh ? "计算中…" : "Calculating…").foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle(zh ? "编辑团体" : "Edit group")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(zh ? "取消" : "Cancel") { channel.finish(Decision(saved: nil)) }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(zh ? "保存" : "Save") {
                        channel.finish(Decision(saved: GroupDraft(name: name, guests: draft.guests)))
                    }
                    .disabled(name.isEmpty)
                }
            }
            .onChange(of: draft) { _, value in channel.send(value) }
        }
    }
}
