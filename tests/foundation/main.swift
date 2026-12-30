import Foundation

print("""
    // Generated on an iOS simulator by tests/foundation/record-ios. Do not edit.
    extension FoundationComparison {
        static let reference = [
    """)
for (name, value) in FoundationComparison.samples().sorted(by: { $0.key < $1.key }) {
    print("        \(String(reflecting: name)): \(String(reflecting: value)),")
}
print("""
        ]
    }
    """)
