// An app's file often imports all of these. A name of ours that one of them has too would be ambiguous there, so this file only has to compile.
import Combine
import Foundation
import LocalData
import LocalDataUI
#if canImport(_SwiftUICore)
import _SwiftUICore
#else
import SwiftUI
#endif
import XCTest

private struct Named: LocalRecord {
    static let table = "named"
    let id: Int
}

private struct NamedView: View {
    @LiveQuery(Named.self) var rows: LiveQueryState<Named>
    var body: some View { Text("") }
}

final class NamesTests: XCTestCase {
    func testPublicNamesAreNotAmbiguousBesideSwiftUIAndCombine() {
        let create: @Sendable (WriteTransaction) throws -> Void = { try $0.execute("CREATE TABLE named(id INTEGER PRIMARY KEY)") }
        let steps: [Migration] = [Migration("one", create)]
        let query: SQL = "WHERE id = \(1)"
        let names: [Any.Type] = [Database.self, DatabaseError.self, LiveQueryError.self, NamedView.self]
        XCTAssertEqual(steps.count + names.count, 5)
        XCTAssertNotEqual(query, "")
    }
}
