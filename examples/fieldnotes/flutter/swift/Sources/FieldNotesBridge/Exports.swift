import FieldNotesCore
import FieldNotesUI
import FlutterBackend
import SwiftUI

@MainActor private var persistentLaunch: FieldNotesLaunch?

@_cdecl("fieldnotes_setup")
public func fieldnotes_setup(_ demo: Int32) {
    precondition(sf_check_threads() == 3, "Dart must run on the main thread")
    MainActor.assumeIsolated {
        Session.makeScene = { _, backend in
            // The host installs the notification service during attach, before creating the scene.
            let launch = FieldNotesLaunch.forAttachment(
                demo: demo != 0, persistent: &persistentLaunch, make: FieldNotesLaunch.init(demo:))
            return ViewGraph(rootView: FieldNotesRootView(launch: launch), backend: backend)
        }
    }
}
