import CHost
import Foundation
import _SwiftUICore

struct RestorationCheck: View {
    @SceneStorage("process") private var previous: Int32 = 0
    @SceneStorage("path") private var path: [Int] = []
    @SceneStorage("draft") private var draft = ""
    @State private var observed = false

    var body: some View {
        NavigationStack(path: $path) {
            Button("Prepare restoration") {
                previous = ProcessInfo.processInfo.processIdentifier
                draft = "Saved draft"
                path = [42]
            }
            .navigationDestination(for: Int.self) { value in
                VStack {
                    Text("Item \(value)")
                    TextField("Draft", text: $draft)
                }
            }
        }.onAppear {
            guard !observed else { return }
            observed = true
            let process = ProcessInfo.processInfo.processIdentifier
            guard previous != 0, previous != process else {
                sf_log("GATE restore info prepare, background, end the process, reopen from the launcher or Recents")
                return
            }
            let matches = path == [42] && draft == "Saved draft"
            sf_log("GATE restore state \(matches ? "PASS" : "FAIL") new-process")
            sf_log("GATE restore DONE \(matches ? 1 : 0)/1")
        }
    }
}

/// The page and visit number survive the process. The delivery log must not.
struct RestorationEntries: View {
    @SceneStorage("visit") private var visit = 0
    @SceneStorage("previous") private var previous: Int32 = 0
    @SceneStorage("route") private var path: [String] = []
    @State private var origin = ""
    @State private var links: [String] = []

    var body: some View {
        VStack {
            Text(origin)
            Text("Links \(links.count)")
            Text(links.last ?? "None")
            NavigationStack(path: $path) {
                Text("Page home")
                    .navigationDestination(for: String.self) { Text("Page \($0)") }
            }
        }.onAppear {
            guard origin.isEmpty else { return }
            origin = "Start \(visit) \(previous) \(path.last ?? "home")"
            previous = ProcessInfo.processInfo.processIdentifier
            visit += 1
        }.onOpenURL { url in
            let link = url.absoluteString
            links.append(origin.isEmpty ? "early" : link)
            path = [url.host ?? "missing"]
            sf_log("GATE entries info delivery \(links.count) \(origin) \(link)")
        }
    }
}
