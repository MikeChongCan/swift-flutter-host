import CHost
import Foundation
import UniformTypeIdentifiers
import _SwiftUICore

/// The same destinations receive a local selection and an Android drop.
struct TransferChecks: View {
    @State private var inbox = ["One", "Two", "Three"]
    @State private var archive = ["Four"]
    @State private var feedback = "Drop here"
    @State private var hovered = false
    @State private var shared = "Waiting for a share"

    var body: some View {
        VStack(spacing: 18) {
            Text("Drag One or Two together")
            ForEach(inbox, id: \.self) { item in
                Text(item).frame(width: 180, height: 44)
                    .background(Color.blue.opacity(0.2))
                    .draggable(containerItemID: item)
            }
            Text(archive.joined(separator: ", "))
                .frame(width: 260, height: 76)
                .background(hovered ? Color.green.opacity(0.3) : Color.gray.opacity(0.2))
                .dropDestination(for: String.self) { values, session in
                    let local = session.localSession != nil
                    if local { inbox.removeAll { values.contains($0) } }
                    archive.insert(contentsOf: values, at: 0)
                    let ok = local ? values == ["One", "Two"] && inbox == ["Three"] : !values.isEmpty
                    record(local ? "selection" : "text", ok)
                }
                .onDropSessionUpdated { session in
                    switch session.phase {
                    case .entering, .active: hovered = true
                    default: hovered = false
                    }
                }
            Text("Drag this preview").draggable("Neutral note") {
                Text("Lifted note").padding(8).background(Color.yellow)
            }
            Text(feedback).frame(width: 260, height: 72)
                .background(Color.blue.opacity(0.2))
                .onDrop(of: [.fileURL, .plainText], isTargeted: nil) { providers in
                    feedback = "Received \(providers.count)"
                    let supported = providers.allSatisfy {
                        $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) ||
                            $0.hasItemConformingToTypeIdentifier(UTType.plainText.identifier)
                    }
                    record("provider", !providers.isEmpty && supported)
                    return supported
                }
            Text(shared)
        }
        .dragContainer(for: String.self, itemID: \.self) { $0 }
        .dragContainerSelection(["One", "Two"])
        .onContinueUserActivity("dev.swift_host.share") { activity in
            let count = (activity.userInfo?["items"] as? [NSItemProvider])?.count ?? 0
            let urls = activity.userInfo?["urls"] as? [URL] ?? []
            let text = activity.userInfo?["text"] as? [String] ?? []
            shared = "Received \(count) shared items"
            let readable = urls.filter(\.isFileURL).allSatisfy { FileManager.default.isReadableFile(atPath: $0.path) }
            record("share", count > 0 && readable && (!text.isEmpty || !urls.isEmpty))
        }
    }

    private func record(_ name: String, _ passed: Bool) {
        sf_log("GATE transfer \(name) \(passed ? "PASS" : "FAIL") delivery")
        sf_log("GATE transfer DONE \(passed ? 1 : 0)/1")
    }
}
