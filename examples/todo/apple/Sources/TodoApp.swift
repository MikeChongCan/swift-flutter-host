import Foundation
import SwiftUI
import TodoCore
import TodoUI

@main
struct TodoApp: App {
    private let store = TodoRootView.makeStore(
        demo: DemoSeed.isEnabled,
        directory: .applicationSupportDirectory
    )

    var body: some Scene {
        WindowGroup {
            TodoRootView(store: store)
        }
    }
}
