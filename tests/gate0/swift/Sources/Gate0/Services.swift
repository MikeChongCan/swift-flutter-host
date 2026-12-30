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
            #if os(Android)
            PhotoSelectionChecks()
            #endif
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
private struct PhotoSelectionChecks: View {
    @State private var selection: [PhotosPickerItem] = []
    @State private var beforeCancel: [PhotosPickerItem] = []
    @State private var cancelling = false
    @State private var results: [String: Bool] = [:]

    var body: some View {
        HStack(spacing: 20) {
            PhotosPicker(selection: $selection, maxSelectionCount: 2, matching: .images) { Text("Pick two photos") }
            Button("Open and cancel") {
                beforeCancel = selection
                cancelling = true
            }
            .disabled(selection.count != 2)
        }
        .photosPicker(isPresented: $cancelling, selection: $selection, maxSelectionCount: 2, matching: .images)
        .onChange(of: selection) { _, items in
            Task {
                var photos: [Data] = []
                for item in items {
                    if let data = try? await item.loadTransferable(type: Data.self), UIImage(data: data) != nil {
                        photos.append(data)
                    }
                }
                check("two-images", photos.count == 2 && photos[0] != photos[1])
            }
        }
        .onChange(of: cancelling) { _, presented in
            if !presented { check("cancel-preserves", selection == beforeCancel) }
        }
    }

    private func check(_ name: String, _ passed: Bool) {
        results[name] = passed
        sf_log("GATE photos \(name) \(passed ? "PASS" : "FAIL")")
        if results.count == 2 { sf_log("GATE photos DONE \(results.values.filter { $0 }.count)/2") }
    }
}

/// Run the services scene twice, restarting the process between runs.
private func checkPrivateFolders() {
    let files = FileManager.default
    let home = ProcessInfo.processInfo.environment["HOME"] ?? ""
    let root = URL(fileURLWithPath: home, isDirectory: true).resolvingSymlinksInPath().path

    func isBelowHome(_ directory: URL) -> Bool {
        let target = directory.standardizedFileURL
        var ancestor = target
        // Resolving a missing leaf can leave symlinks in the whole path unresolved.
        while !files.fileExists(atPath: ancestor.path) {
            guard (try? files.destinationOfSymbolicLink(atPath: ancestor.path)) == nil else { return false }
            let parent = ancestor.deletingLastPathComponent()
            guard parent.path != ancestor.path else { return false }
            ancestor = parent
        }
        let resolved = ancestor.resolvingSymlinksInPath().path
        return resolved.hasPrefix(root + "/") || (resolved == root && ancestor.path != target.path)
    }

    var passed = 0
    for (name, directory) in [("documents", URL.documentsDirectory), ("support", URL.applicationSupportDirectory)] {
        guard home.hasPrefix("/"), root != "/", files.fileExists(atPath: root) else {
            sf_log("GATE folders \(name) FAIL private home unavailable")
            continue
        }
        guard isBelowHome(directory) else {
            if directory.standardizedFileURL == files.temporaryDirectory.standardizedFileURL {
                sf_log("GATE folders \(name) FAIL temporary directory fallback")
            } else if files.homeDirectoryForCurrentUser.resolvingSymlinksInPath().path != root {
                sf_log("GATE folders \(name) FAIL Foundation home differs from private home")
            } else {
                sf_log("GATE folders \(name) FAIL outside private home")
            }
            continue
        }
        if name == "documents" {
            let expected = URL(fileURLWithPath: root, isDirectory: true).appendingPathComponent("Documents", isDirectory: true)
            var isDirectory: ObjCBool = false
            guard files.fileExists(atPath: directory.path, isDirectory: &isDirectory), isDirectory.boolValue,
                  directory.resolvingSymlinksInPath().path == expected.resolvingSymlinksInPath().path else {
                sf_log("GATE folders documents FAIL private Documents directory unavailable at startup")
                continue
            }
        }
        do {
            try files.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            sf_log("GATE folders \(name) FAIL create directory")
            continue
        }
        guard directory.resolvingSymlinksInPath().path.hasPrefix(root + "/") else {
            sf_log("GATE folders \(name) FAIL outside private home after creation")
            continue
        }
        do {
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
            sf_log("GATE folders \(name) FAIL write or read marker")
        }
    }
    sf_log("GATE folders DONE \(passed)/2")
}
#endif
