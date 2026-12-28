import Foundation
import SwiftUIHeadless
import SwiftUIUIKit
import Testing
import _SwiftUICore

extension Shared {
    @MainActor @Suite struct StringMeasurementTests {
        @Test func emptyStringsDoNotRequireAWindow() {
            let notes = Shared.notes {
                #expect(("" as NSString).size() == .zero)
                #expect(NSAttributedString(string: "").size() == .zero)
            }
            #expect(notes.isEmpty)
        }

        @Test(.enabled(if: Shared.canShowViews)) func sizesUseTheWindowAndIgnoreInkColours() {
            let host = TestHost(Text("Window"))
            defer { withExtendedLifetime(host) {} }
            let font = UIFont.systemFont(ofSize: 20)
            let label = "abcd" as NSString
            #expect(label.size() == CGSize(width: 24, height: 15))
            let plain = label.size(withAttributes: [.font: font])
            #expect(plain == CGSize(width: 40, height: 24))
            let styled = NSMutableAttributedString(string: label as String, attributes: [.font: font])
            styled.addAttributes([.foregroundColor: UIColor.label, .backgroundColor: UIColor.systemBlue], range: NSRange(location: 1, length: 2))
            let notes = Shared.notes {
                #expect(styled.size() == plain)
                #expect(label.size(withAttributes: [.font: font, .foregroundColor: UIColor.systemRed]) == plain)
            }
            #expect(notes.isEmpty)
            #expect(("ab\nc" as NSString).size(withAttributes: [.font: font]) == CGSize(width: 20, height: 48))
        }

        @Test(.enabled(if: Shared.canShowViews)) func mixedFacesKeepTheirOwnAdvancesAndReportTheBoundary() {
            let host = TestHost(Text("Window"))
            defer { withExtendedLifetime(host) {} }
            let styled = NSMutableAttributedString(string: "AB", attributes: [.font: UIFont.systemFont(ofSize: 20)])
            let small = UIFont.monospacedSystemFont(ofSize: 10, weight: .regular)
            styled.append(NSAttributedString(string: "c", attributes: [.font: small]))
            let notes = Shared.notes {
                #expect(styled.size() == CGSize(width: 25, height: 24))
                styled.replaceCharacters(in: NSRange(location: 2, length: 1), with: NSAttributedString(string: "\nc", attributes: [.font: small]))
                #expect(styled.size() == CGSize(width: 20, height: 36))
            }
            #expect(notes == ["NSAttributedString.size: mixed font faces measured separately"])
        }

        @Test(.enabled(if: Shared.canShowViews)) func invalidAttributesAreReported() {
            let host = TestHost(Text("Window"))
            defer { withExtendedLifetime(host) {} }
            let notes = Shared.notes {
                _ = ("a" as NSString).size(withAttributes: [.font: "invalid", .kern: CGFloat.nan, .init("unknown"): true])
            }
            #expect(notes == [
                "String measurement: invalid character spacing",
                "String measurement: invalid font",
                "String measurement: unsupported attribute",
            ])
        }
    }
}
