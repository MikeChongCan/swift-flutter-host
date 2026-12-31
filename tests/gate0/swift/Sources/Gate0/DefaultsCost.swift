#if os(Android)
import Dispatch
import Foundation
import _SwiftUICore

/// One isolated preferences file of the requested size. Keep setup, lookup
/// of the key, verification and Dart calls outside the timed section.
@MainActor private final class DefaultsCost {
    static var current: DefaultsCost?
    let store: UserDefaults
    let slider: AppStorage<Double>
    let keys: [String]
    let name: String
    var expected: [Double]

    init?(count: Int) {
        name = "gate.defaults.cost.\(count)"
        guard let store = UserDefaults(suiteName: name) else { return nil }
        self.store = store
        keys = (0..<count).map { "setting.\($0)" }
        slider = AppStorage(wrappedValue: 0.0, keys[0], store: store)
        expected = Array(repeating: -0.5, count: count)
        for key in keys { store.set(-0.5, forKey: key) }
    }

    /// Verify the entire file without synchronize(), including the last set.
    func verifiedBytes() -> Int64 {
        guard let home = ProcessInfo.processInfo.environment["HOME"],
              let data = try? Data(contentsOf: URL(fileURLWithPath: home + "/Library/Preferences/\(name).plist")),
              let values = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Double],
              values.count == keys.count, keys.indices.allSatisfy({ values[keys[$0]] == expected[$0] })
        else { return -1 }
        return Int64(data.count)
    }

    func measure(_ sample: Int) -> Int64 {
        let sliding = sample > 200
        let index = sliding ? 0 : (sample - 1) % keys.count
        let key = keys[index]
        let value = Double(sample) + 0.5
        let start = DispatchTime.now().uptimeNanoseconds
        if sliding { slider.wrappedValue = value }
        else { store.set(value, forKey: key) }
        let elapsed = DispatchTime.now().uptimeNanoseconds - start
        expected[index] = value
        return Int64(elapsed)
    }
}

/// Negative prepares the suite, zero checks its bytes. Positive samples
/// 1...200 time UserDefaults.set, 201...260 time an AppStorage binding.
@_cdecl("gate0_defaults_cost")
public func defaultsCost(_ sample: Int32) -> Int64 {
    guard Thread.isMainThread else { return -1 }
    return MainActor.assumeIsolated {
        if sample == -5 || sample == -200 { DefaultsCost.current = DefaultsCost(count: -Int(sample)) }
        guard let run = DefaultsCost.current, (-200...260).contains(sample) else { return -1 }
        return sample <= 0 ? run.verifiedBytes() : run.measure(Int(sample))
    }
}
#endif
