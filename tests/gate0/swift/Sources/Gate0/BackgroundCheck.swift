#if os(Android)
import BackgroundTasks
import CHost
import Foundation
import SwiftUIUIKit
import _SwiftUICore

private final class WorkDelegate: NSObject, UIApplicationDelegate {
    static let refresh = "gate.refresh"
    static let process = "gate.process"
    static let origin = "gate.origin"
    @MainActor private(set) var ready = false

    @MainActor func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        let scheduler = BGTaskScheduler.shared
        let first = scheduler.register(forTaskWithIdentifier: Self.refresh, using: .main) { task in
            MainActor.assumeIsolated {
                let live = task is BGAppRefreshTask && sf_is_process_main_thread() && !UIApplication.shared.connectedScenes.isEmpty
                task.setTaskCompleted(success: live)
                sf_log("GATE B7 refresh \(live ? "PASS" : "FAIL") foreground")
                if live {
                    Task { await Self.scheduleColdLaunch() }
                } else {
                    sf_log("GATE B7 DONE 2/4")
                }
            }
        }
        let second = scheduler.register(forTaskWithIdentifier: Self.process, using: .main) { task in
            task.expirationHandler = {
                sf_log("GATE B7 process FAIL expired")
                sf_log("GATE B7 DONE 3/4")
            }
            // The worker's Dart pump must also deliver a later main-queue job.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                let old = UserDefaults.standard.integer(forKey: Self.origin)
                let current = ProcessInfo.processInfo.processIdentifier
                let success = old != 0 && old != Int(current) && task is BGProcessingTask && sf_is_process_main_thread()
                    && UIApplication.shared.applicationState == .background && UIApplication.shared.connectedScenes.isEmpty
                task.setTaskCompleted(success: success)
                sf_log("GATE B7 process \(success ? "PASS" : "FAIL") previous=\(old) current=\(current) windows=\(UIApplication.shared.connectedScenes.count)")
                sf_log("GATE B7 DONE \(success ? 4 : 3)/4")
            }
        }
        ready = first && second
        return ready
    }

    @MainActor private static func scheduleColdLaunch() async {
        let pid = Int(ProcessInfo.processInfo.processIdentifier)
        UserDefaults.standard.set(pid, forKey: origin)
        UserDefaults.standard.synchronize()
        let request = BGProcessingTaskRequest(identifier: process)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 45)
        do {
            try await BGTaskScheduler.shared.submitTaskRequest(request)
            sf_log("GATE B7 info queued pid=\(pid) background now and end process without force-stop")
        } catch {
            sf_log("GATE B7 process FAIL \(error)")
            sf_log("GATE B7 DONE 3/4")
        }
    }
}

struct BackgroundCheck: View {
    @UIApplicationDelegateAdaptor(WorkDelegate.self) private var delegate
    @State private var started = false

    var body: some View {
        Text("Background work").task {
            guard !started else { return }
            started = true
            let scheduler = BGTaskScheduler.shared
            var passed = 0
            do {
                guard delegate.ready else { throw BGTaskScheduler.Error(.notPermitted) }
                scheduler.cancelAllTaskRequests()
                let first = BGProcessingTaskRequest(identifier: WorkDelegate.process)
                first.earliestBeginDate = Date(timeIntervalSinceNow: 3600)
                try await scheduler.submitTaskRequest(first)
                let replacement = BGProcessingTaskRequest(identifier: WorkDelegate.process)
                replacement.requiresNetworkConnectivity = true
                replacement.requiresExternalPower = true
                let expected = Date(timeIntervalSinceNow: 7200)
                replacement.earliestBeginDate = expected
                try await scheduler.submitTaskRequest(replacement)
                let pending = await scheduler.pendingTaskRequests()
                guard pending.count == 1, let copy = pending.first as? BGProcessingTaskRequest,
                      copy.identifier == WorkDelegate.process, copy.requiresNetworkConnectivity, copy.requiresExternalPower,
                      let date = copy.earliestBeginDate, abs(date.timeIntervalSince(expected)) < 0.01 else {
                    sf_log("GATE B7 replace FAIL pending=\(pending.count)")
                    sf_log("GATE B7 DONE 0/4")
                    return
                }
                sf_log("GATE B7 replace PASS network power date")
                passed += 1
                scheduler.cancel(taskRequestWithIdentifier: copy.identifier)
                guard await scheduler.pendingTaskRequests().isEmpty else {
                    sf_log("GATE B7 cancel FAIL still pending")
                    sf_log("GATE B7 DONE 1/4")
                    return
                }
                sf_log("GATE B7 cancel PASS empty")
                passed += 1
                try await scheduler.submitTaskRequest(BGAppRefreshTaskRequest(identifier: WorkDelegate.refresh))
            } catch {
                sf_log("GATE B7 submit FAIL \(error)")
                sf_log("GATE B7 DONE \(passed)/4")
            }
        }
    }
}
#endif
