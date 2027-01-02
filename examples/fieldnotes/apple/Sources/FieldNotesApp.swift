import FieldNotesCore
import FieldNotesUI
import SwiftUI

@main
struct FieldNotesApp: App {
    private let launch = FieldNotesLaunch(demo: DemoSeed.isEnabled)

    var body: some Scene {
        WindowGroup {
            FieldNotesRootView(launch: launch)
        }
    }
}
