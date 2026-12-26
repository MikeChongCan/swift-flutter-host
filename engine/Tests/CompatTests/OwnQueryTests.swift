import OwnQuery
import SwiftUI
import Testing

/// SwiftData's `Query` comes only with `import SwiftData`, as on Apple platforms: here the name is the app's own.
private func count(_ query: Query) -> Int {
    if case .one(let number) = query { number } else { 0 }
}

@Test func anAppMayHaveItsOwnQuery() { #expect(count(.one(3)) == 3 && count(.all) == 0) }
