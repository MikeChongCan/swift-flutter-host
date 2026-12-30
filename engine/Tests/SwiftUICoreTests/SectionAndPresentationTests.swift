import Foundation
import Observation
import Testing
import SwiftUIHeadless
@testable import _SwiftUICore

@MainActor @Suite(.serialized)
struct SectionAndPresentationTests {
    @Observable final class SwipeLog {
        var changes: [String] = []
    }

    @Test func sectionMarginsReplaceDefaultMarginsAroundHeaderAndCells() throws {
        func list(_ top: CGFloat?, _ leading: CGFloat?) -> some View {
            List {
                Section("First section") { Text("First item") }
                    .listSectionMargins(.top, top)
                    .listSectionMargins(.leading, leading)
                Section("Another section") { Text("Unmodified item") }
            }
            .listStyle(.insetGrouped)
        }
        let baseline = TestHost(list(nil, nil), interfaceFamily: .phone)
        let changed = TestHost(list(30, 42), interfaceFamily: .phone)
        let initialHeader = try #require(baseline.view(withText: "First section")).absoluteFrame
        let revisedHeader = try #require(changed.view(withText: "First section")).absoluteFrame
        #expect(abs(revisedHeader.minY - initialHeader.minY - 30) < 0.001)
        #expect(revisedHeader.minX - initialHeader.minX == 26)
        let initialRow = try #require(baseline.view(withText: "First item")).absoluteFrame
        let revisedRow = try #require(changed.view(withText: "First item")).absoluteFrame
        #expect(revisedRow.minX - initialRow.minX == 26)
        let other = try #require(changed.view(withText: "Unmodified item")).absoluteFrame
        #expect(other.minX == initialRow.minX)
    }

    @Test func sectionIndexJumpsToAnUnmountedSection() throws {
        func screen(_ visibility: Visibility) -> some View {
            List {
                ForEach(["Alpha", "Beta", "Zulu"], id: \.self) { section in
                    Section(section) {
                        ForEach(0..<9) { index in Text("\(section) item \(index)").frame(height: 48) }
                    }
                    .sectionIndexLabel(String(section.prefix(1)))
                }
            }
            .listStyle(.plain)
            .listSectionIndexVisibility(visibility)
        }
        let host = TestHost(screen(.automatic), size: CGSize(width: 390, height: 334), interfaceFamily: .phone)
        #expect(!host.texts.contains("Zulu"))
        let entry = try #require(host.allViews.first { $0.accessibility?.label == "Jump to Z" && $0.node?.actions.primary != nil })
        entry.node?.actions.primary?()
        host.flush()
        #expect(host.texts.contains("Zulu"))
        let hidden = TestHost(screen(.hidden), size: CGSize(width: 390, height: 334), interfaceFamily: .phone)
        #expect(!hidden.allViews.contains { $0.accessibility?.label == "Jump to Z" })
    }

    @Test func standaloneSwipeActionsCoordinateAndPublishPresentationChanges() throws {
        let log = SwipeLog()
        let host = TestHost(ScrollView {
            LazyVStack {
                ForEach(["First", "Second"], id: \.self) { row in
                    Text(row)
                        .frame(maxWidth: .infinity, minHeight: 58)
                        .swipeActions(allowsFullSwipe: false) {
                            Button("Archive") {}
                        } onPresentationChanged: { presented in
                            log.changes.append("\(row) \(presented)")
                        }
                }
                Color.clear.frame(height: 900)
            }
        }.swipeActionsContainer(), interfaceFamily: .phone)

        let rows = host.allViews.compactMap { $0.node?.actions.listGesture }.filter { $0.flags & 32 != 0 }
        try #require(rows.count == 2)
        func reveal(_ row: ListGestureAction) {
            row.handle(0, translation: .zero)
            row.handle(1, translation: CGSize(width: -85, height: 0))
            row.handle(2, translation: CGSize(width: -85, height: 0))
            host.flush()
        }
        reveal(rows[0])
        #expect(log.changes == ["First true"])
        reveal(rows[1])
        #expect(log.changes.contains("First false"))
        #expect(log.changes.contains("Second true"))
        let scroll = try #require(host.allViews.first { $0.node?.actions.scrollPhase != nil })
        scroll.node?.actions.scrollPhase?(.interacting)
        host.flush()
        #expect(log.changes.last == "Second false")
    }

    @Test func compactPresentationUsesVerticalPreferenceWhenBothAxesAreCompact() {
        struct Mode: View {
            @Environment(\.isPhoneSheet) var sheet
            @Environment(\.isPhoneCover) var cover
            var body: some View { Text(sheet ? "Sheet" : cover ? "Cover" : "Popover") }
        }
        let presenter = Text("Presenter").popover(isPresented: .constant(true)) {
            Mode().presentationCompactAdaptation(horizontal: .sheet, vertical: .fullScreenCover)
        }
        let host = TestHost(presenter, size: CGSize(width: 390, height: 780), interfaceFamily: .phone)
        host.finishAnimations()
        #expect(host.texts.contains("Sheet"))
        host.graph.setProposedSize(ProposedViewSize(CGSize(width: 390, height: 440)))
        host.flush()
        host.finishAnimations()
        #expect(host.texts.contains("Cover"))
        #expect(!host.texts.contains("Sheet"))
    }

    @Test func phoneSheetCanChooseCenteredPlacementAndScrollFirst() throws {
        let host = TestHost(Text("Base").sheet(isPresented: .constant(true)) {
            Text("Sheet contents").frame(maxWidth: .infinity, maxHeight: .infinity)
                .presentationDetents([.medium, .large])
                .presentationPlacement(.center)
                .presentationContentInteraction(.scrolls)
        }, size: CGSize(width: 400, height: 800), interfaceFamily: .phone)
        host.finishAnimations()
        let card = try #require(host.allViews.first { $0.node?.actions.sheetDrag != nil })
        #expect(abs(card.absoluteFrame.midY - 400) < 10)
        #expect(card.node?.actions.sheetDrag?.scrollsFirst == true)
    }
}
