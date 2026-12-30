import Foundation

let arguments = Array(CommandLine.arguments.dropFirst())
if arguments.first == "--fixture", arguments.count == 2 {
    try LocalizationComparison.writeBundle(at: URL(fileURLWithPath: arguments[1]))
} else {
    let root = try arguments.first.map { URL(fileURLWithPath: $0) } ?? LocalizationComparison.makeBundle()
    defer { if arguments.isEmpty { try? FileManager.default.removeItem(at: root) } }
    guard let bundle = Bundle(url: root) else { fatalError("Unable to open localization fixture") }
    print("""
        // Generated on an iOS simulator by tests/foundation/localization/record-ios. Do not edit.
        extension LocalizationComparison {
            static let reference = [
        """)
    for (name, value) in LocalizationComparison.samples(in: bundle).sorted(by: { $0.key < $1.key }) {
        print("        \(String(reflecting: name)): \(String(reflecting: value)),")
    }
    print("""
            ]
        }
        """)
}
