// Services of the system through UIKit's names, on a real phone or PC. The pasteboard is checked by itself; the rest needs a person.
import CHost
import Foundation
import SwiftUIPhotosUI
import SwiftUIQuickLook
import SwiftUIUIKit
import _SwiftUICore

struct Services: View {
    @State private var results: [String] = []
    @State private var photo: PhotosPickerItem?
    @State private var picksAny = false
    @State private var preview: URL?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Button("Open a web page") { open("https://example.com") }
            Button("Open a link that no app knows") { open("nobody-knows-this:1") }
            Button("Open the app's settings") { open(UIApplication.openSettingsURLString) }
            HStack(spacing: 20) {
                Button("Light") { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
                Button("Heavy") { UIImpactFeedbackGenerator(style: .heavy).impactOccurred() }
                Button("Selection") { UISelectionFeedbackGenerator().selectionChanged() }
                Button("Error") { UINotificationFeedbackGenerator().notificationOccurred(.error) }
            }
            Button("Say \"Saved\" to a screen reader") { UIAccessibility.post(notification: .announcement, argument: "Saved") }
            Button("Paste from another app") { results.append("pasted: \(UIPasteboard.general.string ?? "nothing")") }
            HStack(spacing: 20) {
                PhotosPicker(selection: $photo, matching: .images) { Text("Pick a photo") }
                Button("Pick a photo or video") { picksAny = true }
            }
            HStack(spacing: 20) {
                Button("Open a text file") { show("\u{E9} note.txt") }
                Button("Open a file of no kind") { show("a.nobodyknows") }
            }
            ForEach(results.indices, id: \.self) { Text(results[$0]) }
        }
        .padding(24)
        .photosPicker(isPresented: $picksAny, selection: $photo)
        .quickLookPreview(Binding(get: { preview }, set: {
            // As apps do it: the file is only there for the preview.
            if let preview { try? FileManager.default.removeItem(at: preview) }
            preview = $0
            results.append("preview closed")
            sf_log("GATE services info preview closed")
        }))
        .onChange(of: photo) { _, item in
            guard let item else { return }
            photo = nil
            Task { await read(item) }
        }
        .task {
            #if os(Android)
            checkPrivateFolders()
            checkKeychain()
            checkPortability()
            #endif
            // Android shows the text to the app only when its window has the focus.
            try? await Task.sleep(for: .seconds(1))
            let text = "h\u{E9}llo \u{1F44B}\nline 2"
            UIPasteboard.general.string = text
            check("pasteboard-text", UIPasteboard.general.string == text)
            UIPasteboard.general.string = nil
            check("pasteboard-empty", UIPasteboard.general.string == nil)
            sf_log("GATE services DONE \(results.filter { $0.hasSuffix("PASS") }.count)/2")
        }
    }

    private func check(_ name: String, _ isRight: Bool) {
        let line = "\(name) \(isRight ? "PASS" : "FAIL")"
        results.append(line)
        sf_log("GATE services \(line)")
    }

    private func read(_ item: PhotosPickerItem) async {
        let type = item.supportedContentTypes.first?.identifier ?? "?"
        var line = "picked \(type): "
        do {
            let data = try await item.loadTransferable(type: Data.self)
            line += "\(data?.count ?? -1) bytes, size \(data.flatMap { UIImage(data: $0) }?.size ?? .zero)"
        } catch {
            line += "\(error)"
        }
        results.append(line)
        sf_log("GATE services info \(line)")
    }

    private func show(_ name: String) {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        do {
            try Data("h\u{E9}llo from the app".utf8).write(to: file)
            preview = file
        } catch {
            results.append("\(error)")
        }
    }

    private func open(_ link: String) {
        UIApplication.shared.open(URL(string: link)!) { isOpen in
            results.append("opened: \(isOpen)")
            sf_log("GATE services info opened \(link): \(isOpen)")
        }
    }
}

#if os(Android)
/// Run the services scene twice, restarting the process between runs.
private func checkPrivateFolders() {
    let files = FileManager.default
    let home = ProcessInfo.processInfo.environment["HOME"] ?? ""
    let root = URL(fileURLWithPath: home).resolvingSymlinksInPath().path
    var passed = 0
    for (name, directory) in [("documents", URL.documentsDirectory), ("support", URL.applicationSupportDirectory)] {
        do {
            guard !home.isEmpty, root != "/", directory.resolvingSymlinksInPath().path.hasPrefix(root + "/") else {
                sf_log("GATE folders \(name) FAIL outside private home")
                continue
            }
            try files.createDirectory(at: directory, withIntermediateDirectories: true)
            let marker = directory.appendingPathComponent("gate-folder-\(name)")
            let bytes = Data(name.utf8)
            let existed = files.fileExists(atPath: marker.path)
            if !existed { try bytes.write(to: marker, options: .atomic) }
            guard try Data(contentsOf: marker) == bytes else {
                sf_log("GATE folders \(name) FAIL contents")
                continue
            }
            sf_log("GATE folders \(name) PASS \(existed ? "reopened" : "created")")
            passed += 1
        } catch {
            sf_log("GATE folders \(name) FAIL \(error.localizedDescription)")
        }
    }
    sf_log("GATE folders DONE \(passed)/2")
}
#endif
