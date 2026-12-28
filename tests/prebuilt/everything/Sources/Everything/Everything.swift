import Charts
import Combine
import CryptoKit
import FlutterBackend
import LocalData
import LocalDataUI
import Network
import os
import SQLite3
import SwiftData
import SwiftUI

// Uses each module that an app can import from a prebuilt archive, so that each one must compile and link.

@Model final class Note {
    var title: String
    init(title: String) { self.title = title }
}

struct StoredNote: LocalData.Record {
    static let table = "notes"
    let id: Int
}

struct Everything: View {
    @Query private var notes: [Note]
    @LiveQuery(StoredNote.self, "ORDER BY id") private var storedNotes: LiveQueryState<StoredNote>

    var body: some View {
        Chart {
            BarMark(x: .value("x", 1), y: .value("y", notes.count))
            if case let .value(rows) = storedNotes {
                BarMark(x: .value("x", 2), y: .value("y", rows.count))
            }
        }
    }
}

@_cdecl("everything")
public func everything() -> Int32 {
    var result = sqlite3_libversion_number()
    result += Int32(SHA256.hash(data: Data("everything".utf8)).reduce(0) { $0 + Int($1) })
    let sum = Just(1).sink { result += Int32($0) }
    sum.cancel()
    Logger(subsystem: "everything", category: "test").info("linked")
    let connection = NWConnection(to: .hostPort(host: "localhost", port: 80), using: .tcp)
    connection.cancel()
    result += MainActor.assumeIsolated {
        Int32(MemoryLayout.size(ofValue: Everything().body.localDatabase(nil))) + Int32(String(describing: FlutterBackend.self).count)
    }
    return result
}
