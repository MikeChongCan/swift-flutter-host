import UniformTypeIdentifiers
import SwiftUIAuthenticationServices
import CHost
import Foundation
import SwiftUIUIKit
import _SwiftUICore

struct ActivityChecks: View {
    @State private var results: [String: Bool] = [:]
    @State private var sheet = false
    @State private var importing = false
    @State private var exporting = false
    @State private var folder = false
    private let checks = ["share", "cancel", "files", "folder", "export", "import-cancel", "web", "back", "one-session"]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("System activities")
                ShareLink("Check subject and URL", item: URL(string: "https://example.org")!, subject: Text("Sample"), message: Text("Read this"))
                Button("Choose a target for two files") { shareFiles() }
                Button("Cancel the share sheet") { sheet = true }
                Button("Pick two files, then repeat and cancel") { importing = true }
                Button("Pick a small folder") { folder = true }
                Button("Save a note") { exporting = true }
                Button("Open local page and tap Return") { signIn(false) }
                Button("Open local page and press Back") { signIn(true) }
                ForEach(checks, id: \.self) { key in
                    Text(key + (results[key].map { $0 ? " PASS" : " FAIL" } ?? " …"))
                }
            }.padding(20)
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.plainText, .image], allowsMultipleSelection: true) { result in
            let files = (try? result.get()) ?? []
            check("files", files.count == 2 && files.allSatisfy { FileManager.default.isReadableFile(atPath: $0.path) })
        } onCancellation: { check("import-cancel", true) }
        .fileImporter(isPresented: $folder, allowedContentTypes: [.folder]) { result in
            check("folder", (try? FileManager.default.contentsOfDirectory(at: result.get(), includingPropertiesForKeys: nil)) != nil)
        }
        .fileExporter(isPresented: $exporting, contentType: .plainText, defaultFilename: "Note", write: {
            try Data("Gate note".utf8).write(to: $0)
        }) { result in check("export", (try? result.get().scheme) == "content") }
        .sheet(isPresented: $sheet) { ShareSheet { check("cancel", $0) } }
    }

    private func signIn(_ cancel: Bool) {
        let url = URL(string: "http://127.0.0.1:39177/")!
        let session = ASWebAuthenticationSession(url: url, callbackURLScheme: "gate17") { link, error in
            if cancel { check("back", link == nil && (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin) }
            else { check("web", link?.absoluteString == "gate17://done?value=17#ok" && error == nil) }
        }
        guard session.start() else { return check(cancel ? "back" : "web", false) }
        let other = ASWebAuthenticationSession(url: url, callbackURLScheme: "gate17") { _, _ in }
        check("one-session", !other.canStart)
    }

    private func shareFiles() {
        do {
            let urls = try ["first", "second"].map { name in
                let file = FileManager.default.temporaryDirectory.appendingPathComponent(name + ".txt")
                try Data(name.utf8).write(to: file)
                return file
            }
            let share = UIActivityViewController(activityItems: urls, applicationActivities: nil)
            share.completionWithItemsHandler = { type, completed, _, error in
                check("share", completed && type != nil && error == nil)
            }
            UIViewController().present(share, animated: true)
        } catch { check("share", false) }
    }

    private func check(_ name: String, _ ok: Bool) {
        results[name] = ok
        sf_log("GATE activities \(name) \(ok ? "PASS" : "FAIL")")
        if results.count == checks.count {
            sf_log("GATE activities DONE \(results.values.filter { $0 }.count)/\(checks.count)")
        }
    }
}

private struct ShareSheet: UIViewControllerRepresentable {
    let cancelled: (Bool) -> Void
    func makeUIViewController(context: Context) -> UIActivityViewController {
        let share = UIActivityViewController(activityItems: ["Sample"], applicationActivities: nil)
        share.completionWithItemsHandler = { _, completed, _, error in cancelled(!completed && error == nil) }
        return share
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
