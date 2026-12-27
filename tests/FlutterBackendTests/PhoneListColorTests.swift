import Foundation
import Testing
@testable import FlutterBackend
import _SwiftUICore

extension SessionTests {
    private func listColors(_ scheme: ColorScheme) throws -> Batch {
        let host = session(List {
            Section {
                NavigationLink {
                    Text("Detail")
                } label: {
                    Text("Count").foregroundStyle(.secondary)
                }
                Text("Amount").foregroundStyle(.secondary)
                Text("Explicit").foregroundStyle(Color.secondary)
                HStack { Text("Custom").foregroundStyle(.secondary) }.foregroundStyle(Color.black)
            } header: {
                Text("Title")
            } footer: {
                Text("Note")
            }
        }.listStyle(.insetGrouped).environment(\.colorScheme, scheme))
        host.frame(time: 100, size: CGSize(width: 393, height: 700), pixelRatio: 3)
        return Batch(try #require(host.takeBatch()))
    }

    @Test func phoneListSecondaryUsesRowForegroundOnlyInsideCells() throws {
        for scheme in [ColorScheme.light, .dark] {
            let colors = try listColors(scheme).textColors
            let row: UInt32 = scheme == .dark ? 0x80FF_FFFF : 0x8000_0000
            let label: UInt32 = scheme == .dark ? 0x99EB_EBF5 : 0x993C_3C43
            #expect(colors["Count"] == row)
            #expect(colors["Amount"] == row)
            #expect(colors["Explicit"] == label)
            #expect(colors["Custom"] == 0x8000_0000)
            #expect(colors["Title"] == label)
            #expect(colors["Note"] == label)
        }
    }

    @Test func phoneListSeparatorsUseCardContrast() throws {
        for scheme in [ColorScheme.light, .dark] {
            let batch = try listColors(scheme)
            let separator: UInt32 = scheme == .dark ? 0x21FF_FFFF : 0x1700_0000
            let mark = try #require(batch.shapes.first { $0.size == CGSize(width: 7, height: 12) })
            #expect(mark.stroke == (scheme == .dark ? 0x4DEB_EBF5 : 0x4D3C_3C43))
            #expect(abs(mark.lineWidth - 1.92) < 0.001)
            let lines = batch.colorValues.filter { id, _ in
                guard let size = batch.frames[id] else { return false }
                return size.width > 0 && size.height > 0 && size.height <= 1
            }
            #expect(lines.count == 3)
            #expect(lines.values.allSatisfy { $0 == separator })
        }
    }
}
