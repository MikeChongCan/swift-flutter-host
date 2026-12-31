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
