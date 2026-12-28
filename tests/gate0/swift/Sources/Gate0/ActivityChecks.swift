import CHost
import Foundation
import SwiftUIUIKit
import _SwiftUICore

struct ActivityChecks: View {
    @State private var results: [String: Bool] = [:]
    @State private var sheet = false
    private let checks = ["share", "cancel"]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("System activities")
                ShareLink("Check subject and URL", item: URL(string: "https://example.org")!, subject: Text("Sample"), message: Text("Read this"))
                Button("Choose a target for two files") { shareFiles() }
                Button("Cancel the share sheet") { sheet = true }
                ForEach(checks, id: \.self) { key in
                    Text(key + (results[key].map { $0 ? " PASS" : " FAIL" } ?? " …"))
                }
            }.padding(20)
        }
        .sheet(isPresented: $sheet) { ShareSheet { check("cancel", $0) } }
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
