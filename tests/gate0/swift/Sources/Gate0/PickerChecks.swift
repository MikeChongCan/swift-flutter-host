import CHost
import Foundation
import Observation
import UniformTypeIdentifiers
import _SwiftUICore

/// The Android activity supplies the choices through a private document provider.
@MainActor @Observable
private final class PickerRun {
    let cases = ["open", "second", "read", "query", "slow", "close", "cleanup"]
    var presenting = false
    var current = ""
    var outcomes: [String: Bool] = [:]
    private var started: [String: ContinuousClock.Instant] = [:]
    private var answers: [String] = []

    func run() async {
        guard current.isEmpty else { return }
        for key in cases {
            current = key
            started[key] = .now
            presenting = true
            let until = ContinuousClock.now + .seconds(7)
            while presenting || (key != "open" && outcomes[key] == nil) || (key == "second" && outcomes["open"] == nil) {
                if .now >= until {
                    sf_log("GATE picker \(key) FAIL missing dismissal or result")
                    outcomes[key] = false
                    done()
                    return
                }
                do { try await Task.sleep(for: .milliseconds(40)) } catch { return }
            }
            // Let the false binding reach the view before reusing it. The first open is still blocked.
            do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
        }
        done()
    }

    func answer(_ key: String, _ result: Result<[URL], any Error>?) {
        let elapsed = (started[key] ?? .now).duration(to: .now)
        let unique = outcomes[key] == nil
        let ok: Bool
        switch result {
        case .failure(let error):
            ok = ["open", "read", "query"].contains(key) && (error as? CocoaError)?.code == .fileReadUnknown
                && elapsed >= .milliseconds(1400) && elapsed < .seconds(3)
        case .success(let files):
            ok = files.count == 1 && (try? Data(contentsOf: files[0])) == Data(key.utf8)
                && !["open", "read", "query"].contains(key)
                && (key != "second" || answers.isEmpty) && (key != "slow" || elapsed > .milliseconds(1500))
        case nil: ok = false
        }
        answers.append(key)
        outcomes[key] = ok && unique
        sf_log("GATE picker \(key) \(ok && unique ? "PASS" : "FAIL") \(elapsed)")
    }

    private func done() {
        let passed = cases.filter { outcomes[$0] == true }.count
        sf_log("GATE picker DONE \(passed)/\(cases.count)")
    }
}

struct PickerChecks: View {
    @State private var run = PickerRun()

    var body: some View {
        @Bindable var model = run
        let key = model.current
        VStack(spacing: 12) {
            Text("Document provider")
            ForEach(model.cases, id: \.self) { name in
                Text(name + (model.outcomes[name].map { $0 ? " PASS" : " FAIL" } ?? " …"))
            }
        }
        .fileImporter(isPresented: $model.presenting, allowedContentTypes: [.plainText], allowsMultipleSelection: true) {
            run.answer(key, $0)
        } onCancellation: {
            run.answer(key, nil)
        }
        .task { await run.run() }
    }
}
