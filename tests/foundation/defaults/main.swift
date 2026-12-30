import Foundation
import Synchronization

let suiteName = "foundation-defaults-" + UUID().uuidString
let store = UserDefaults(suiteName: suiteName)!
let count = Mutex(0)
let token = NotificationCenter.default.addObserver(
    forName: UserDefaults.didChangeNotification, object: store, queue: nil
) { _ in count.withLock { $0 += 1 } }

func sample(_ name: String, _ write: () -> Void) {
    let before = count.withLock { $0 }
    write()
    let after = count.withLock { $0 }
    print("\(name): \(after - before)")
}

sample("string") { store.set("value", forKey: "key") }
sample("same-string") { store.set("value", forKey: "key") }
sample("typed-bool") { store.set(true, forKey: "key") }
sample("typed-int") { store.set(1, forKey: "key") }
sample("typed-float") { store.set(Float(1.25), forKey: "key") }
sample("typed-double") { store.set(1.5, forKey: "key") }
sample("typed-url") { store.set(URL(fileURLWithPath: "/sample"), forKey: "key") }
sample("nil-set") { store.set(nil as Any?, forKey: "key") }
sample("nil-missing") { store.set(nil as Any?, forKey: "key") }
store.set("before-nil", forKey: "key")
sample("nil-url") { store.set(nil, forKey: "key") }
store.set("before-remove", forKey: "key")
sample("remove") { store.removeObject(forKey: "key") }
sample("remove-missing") { store.removeObject(forKey: "key") }
sample("domain-write") { store.setPersistentDomain(["key": 1], forName: suiteName) }
sample("domain-same") { store.setPersistentDomain(["key": 1], forName: suiteName) }
sample("domain-remove") { store.removePersistentDomain(forName: suiteName) }
sample("domain-remove-missing") { store.removePersistentDomain(forName: suiteName) }

sample("swift-array") { store.set([true, false], forKey: "array") }
print("swift-array-value: \((store.array(forKey: "array") as? [Bool]) == [true, false])")
let tree: [[String: Any]] = [["booleans": [true, false], "numbers": [4, 7]]]
sample("nested-collections") { store.set(tree, forKey: "tree") }
let saved = (store.array(forKey: "tree") as? [[String: Any]])?.first
let valuesMatch = (saved?["booleans"] as? [Bool]) == [true, false] && (saved?["numbers"] as? [Int]) == [4, 7]
print("nested-collections-value: \(valuesMatch)")
sample("domain-with-array") { store.setPersistentDomain(["array": [4, 7]], forName: suiteName) }
print("domain-with-array-value: \((store.array(forKey: "array") as? [Int]) == [4, 7])")
store.removePersistentDomain(forName: suiteName)

let secondName = suiteName + ".independent"
let second = UserDefaults(suiteName: secondName)!
let secondChanges = Mutex(0)
let secondToken = NotificationCenter.default.addObserver(
    forName: UserDefaults.didChangeNotification, object: second, queue: nil
) { _ in secondChanges.withLock { $0 += 1 } }
let firstBefore = count.withLock { $0 }
second.set(23, forKey: "key")
second.set(true, forKey: "flag")
second.set(2.75, forKey: "number")
let secondValues = second.integer(forKey: "key") == 23 && second.bool(forKey: "flag") && second.double(forKey: "number") == 2.75
let isolated = count.withLock { $0 == firstBefore } && secondChanges.withLock { $0 == 3 }
print("isolated-suite: \(secondValues && isolated)")
NotificationCenter.default.removeObserver(secondToken)
second.removePersistentDomain(forName: secondName)
NotificationCenter.default.removeObserver(token)

let standard = UserDefaults.standard
let standardKey = "foundation-defaults-" + UUID().uuidString
let standardChanges = Mutex(0)
let standardToken = NotificationCenter.default.addObserver(
    forName: UserDefaults.didChangeNotification, object: standard, queue: nil
) { _ in standardChanges.withLock { $0 += 1 } }
standard.set("value", forKey: standardKey)
let stored = standard.string(forKey: standardKey)
standard.removeObject(forKey: standardKey)
NotificationCenter.default.removeObserver(standardToken)
print("standard: \(stored == "value" && standardChanges.withLock { $0 } == 2)")

let workerFinished = DispatchSemaphore(value: 0)
DispatchQueue.global().async {
    let workerSuite = "foundation-defaults-worker-" + UUID().uuidString
    let workerStore = UserDefaults(suiteName: workerSuite)!
    let writer = ObjectIdentifier(Thread.current)
    let sameThread = Mutex(false)
    let workerToken = NotificationCenter.default.addObserver(
        forName: UserDefaults.didChangeNotification, object: workerStore, queue: nil
    ) { _ in sameThread.withLock { $0 = ObjectIdentifier(Thread.current) == writer } }
    workerStore.set("value", forKey: "key")
    NotificationCenter.default.removeObserver(workerToken)
    workerStore.removePersistentDomain(forName: workerSuite)
    print("writer-thread: \(sameThread.withLock { $0 })")
    workerFinished.signal()
}
precondition(workerFinished.wait(timeout: .now() + 5) == .success)
