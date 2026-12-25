// Gate 1, checks R2 and R3: Rust and Swift in one library. Every function here is called by Dart.
import Android
import CHost
import FlutterBackend
import Foundation
import ProbeCore
import SQLite3
import _SwiftUICore

struct Check: Codable {
    var name: String, isPassed: Bool, value: String
}

private struct Scene: View {
    var body: some View { Text("Rust and Swift") }
}

@_cdecl("rust_setup")
public func setup() {
    MainActor.assumeIsolated { Session.makeScene = { _, backend in ViewGraph(rootView: Scene(), backend: backend) } }
}

// MARK: Calls that answer at once

@_cdecl("rust_checks")
public func checks(_ folder: UnsafePointer<CChar>) -> UnsafePointer<CChar> {
    let path = String(cString: folder) + "/gate-\(UUID().uuidString).db"
    defer { try? FileManager.default.removeItem(atPath: path) }
    return json(MainActor.assumeIsolated { [call(), failure(), objects(), oneSQLite(), bothStores(path), cxxLibraries()] })
}

private func call() -> Check {
    let sum = add(a: 40, b: 2), text = try? find(id: 1)
    return Check(name: "R2-call", isPassed: sum == 42 && text == "première tâche ✓", value: "\(sum) \(text ?? "nil")")
}

private func failure() -> Check {
    do {
        return Check(name: "R2-error", isPassed: false, value: "no error, but \(try find(id: 7))")
    } catch CoreError.NotFound(let id) {
        return Check(name: "R2-error", isPassed: id == 7, value: "NotFound(\(id))")
    } catch {
        return Check(name: "R2-error", isPassed: false, value: "another error: \(error)")
    }
}

/// 1,000 objects of Rust, each ends with its last Swift reference.
private func objects() -> Check {
    let before = liveItems()
    var items: [Item]? = (0..<1000).map { Item(name: "item \($0)") }
    let during = liveItems(), name = items?.last?.name() ?? ""
    items = nil
    let after = liveItems()
    return Check(name: "R2-object-freed", isPassed: during == before + 1000 && after == before && name == "item 999", value: "\(before) \(during) \(after)")
}

/// The function that Swift calls is the one that Rust calls.
private func oneSQLite() -> Check {
    let open: @convention(c) (UnsafePointer<CChar>?, UnsafeMutablePointer<OpaquePointer?>?, Int32, UnsafePointer<CChar>?) -> Int32 = sqlite3_open_v2
    let mine = UInt64(UInt(bitPattern: unsafeBitCast(open, to: UnsafeRawPointer.self))), version = String(cString: sqlite3_libversion())
    return Check(name: "R3-one-sqlite", isPassed: mine == sqliteAddress() && version == sqliteVersion() && version == SQLITE_VERSION, value: "\(version) \(sqliteVersion())")
}

/// Rust and Swift write to one store at the same time open in both.
private func bothStores(_ path: String) -> Check {
    var store: OpaquePointer?
    defer { sqlite3_close_v2(store) }
    do {
        let first = try storeAdd(path: path, text: "Rust")
        guard sqlite3_open_v2(path, &store, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK,
              sqlite3_exec(store, "insert into item values ('Swift')", nil, nil, nil) == SQLITE_OK
        else { return Check(name: "R3-both-write", isPassed: false, value: String(cString: sqlite3_errmsg(store))) }
        let all = try storeAdd(path: path, text: "Rust again")
        return Check(name: "R3-both-write", isPassed: first == ["Rust"] && all == ["Rust", "Swift", "Rust again"], value: "\(all.count) rows")
    } catch {
        return Check(name: "R3-both-write", isPassed: false, value: "\(error)")
    }
}

/// Libraries of the app itself with a C++ library in their name. Android's own one is separate and always there.
private func cxxLibraries() -> Check {
    var names: [String] = []
    _ = withUnsafeMutablePointer(to: &names) { names in
        dl_iterate_phdr({ info, _, names in
            if let name = info.pointee.dlpi_name.map({ String(cString: $0) }) { names!.assumingMemoryBound(to: [String].self).pointee.append(name) }
            return 0
        }, names)
    }
    let mine = names.filter { $0.hasPrefix("/data/") }, cxx = mine.filter { $0.contains("libc++") || $0.contains("libstdc++") }
    return Check(name: "R3-one-c++-library", isPassed: cxx.count == 1, value: "\(cxx.count) of \(mine.count) own libraries")
}

// MARK: Calls from a thread of Rust

/// What has come to the main actor, by both ways that an app uses.
@MainActor private var tasks: [Double] = [], blocks: [Double] = []
@MainActor private var wrongThreads = 0

private final class Hop: Listener {
    func onItem(index: UInt32) {
        let start = DispatchTime.now().uptimeNanoseconds, isMain = Thread.isMainThread
        Task { @MainActor in
            tasks.append(milliseconds(since: start))
            if isMain || !Thread.isMainThread { wrongThreads += 1 }
        }
        DispatchQueue.main.async { MainActor.assumeIsolated { blocks.append(milliseconds(since: start)) } }
    }
}

private func milliseconds(since start: UInt64) -> Double { Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6 }

@_cdecl("rust_start")
public func start(_ session: Int32, _ count: UInt32, _ interval: UInt32) -> UnsafePointer<sf_record> {
    callFromDart(session: session) {
        (tasks, blocks, wrongThreads) = ([], [], 0)
        sendFromThread(count: count, intervalMs: interval, listener: Hop())
    }
}

/// Each call arrives once, at most 250 ms after Rust made it.
@_cdecl("rust_arrivals")
public func arrivals(_ count: Int32) -> UnsafePointer<CChar> {
    json(MainActor.assumeIsolated {
        [("R2-thread-to-task", tasks), ("R2-thread-to-main-queue", blocks)].map { name, times in
            let latest = times.max() ?? 0
            return Check(name: name, isPassed: times.count == count && latest <= 250 && wrongThreads == 0, value: "\(times.count)/\(count) latest=\(String(format: "%.1f", latest))ms wrongThreads=\(wrongThreads)")
        }
    })
}

// MARK: Answers

@MainActor private var answer: UnsafeMutablePointer<CChar>?

/// Valid until the next call.
private func json(_ checks: [Check]) -> UnsafePointer<CChar> {
    let text = String(decoding: (try? JSONEncoder().encode(checks)) ?? Data("[]".utf8), as: UTF8.self)
    nonisolated(unsafe) var result: UnsafePointer<CChar>!
    MainActor.assumeIsolated {
        free(answer)
        answer = strdup(text)
        result = UnsafePointer(answer!)
    }
    return result
}
