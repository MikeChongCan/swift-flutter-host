import Foundation
import Observation
import Testing
@testable import _SwiftUICore
import SwiftUIHeadless
@MainActor @Observable private final class PhoneListRows { var names: [String] = [] }


@MainActor
struct PhoneListTests {
    private func phone<V: View>(_ view: V, width: CGFloat = 402, height: CGFloat = 874,
                                insets: EdgeInsets = EdgeInsets(top: 62, bottom: 34)) -> TestHost {
        TestHost(size: CGSize(width: width, height: height), interfaceFamily: .phone) { backend in
            let graph = ViewGraph(rootView: view, backend: backend)
            graph.setSafeAreaInsets(container: insets, keyboard: EdgeInsets())
            return graph
        }
    }

    private func cells(_ host: TestHost) -> [HeadlessView] {
        let scroll = host.allViews.first { if case .scrollView = $0.content { return true }; return false }
        return (scroll?.allDescendants ?? []).filter { view in
            if case .effect(.clip) = view.content { return view.frame.height >= 44 }
            return false
        }
    }

    private func separators(_ host: TestHost) -> [CGRect] {
        host.allViews.compactMap { view in
            guard case .color = view.content, view.frame.height > 0, view.frame.height <= 1 else { return nil }
            return view.absoluteFrame
        }
    }

    @Test func groupedNavigationRowsUseFullWidthTargetsAndTextAlignedSeparators() throws {
        let host = phone(NavigationStack {
            List {
                NavigationLink(value: 1) {
                    HStack(spacing: 8) {
                        Color.blue.frame(width: 21, height: 16)
                        Text("Home")
                        Spacer()
                        Text("2")
                    }
                }
                NavigationLink("Garden", value: 2)
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Lists")
            .navigationDestination(for: Int.self) { value in Text("Page \(value)") }
        })
        let first = try #require(host.view(withText: "Home"))
        #expect(first.absoluteFrame.minX == 65)
        guard case .text(let text) = first.content else { Issue.record("Expected a row label"); return }
        #expect(text.font.size == 17)
        let button = try #require(host.allViews.first { view in
            if case .button = view.content { return view.allDescendants.contains { $0.text == "Home" } }
            return false
        })
        #expect(button.absoluteFrame == CGRect(x: 16, y: 168, width: 370, height: 52))
        let line = try #require(separators(host).first)
        #expect(line.minX == first.absoluteFrame.minX && line.maxX == 366 && line.maxY == 220)
        #expect(host.backend.unsupported.isEmpty)
        host.tap("Home")
        host.finishAnimations()
        #expect(host.texts.contains("Page 1"))
    }

    @Test func groupedFormSharesRowLayoutAndSeparatesSections() throws {
        let host = phone(Form {
            Section("Tasks") {
                Text("First")
                Text("Second")
            }
            Section {
                Text("Third")
            } footer: {
                Text("Details")
            }
        })
        let rows = cells(host)
        #expect(rows.map(\.absoluteFrame) == [
            CGRect(x: 16, y: 102, width: 370, height: 52),
            CGRect(x: 16, y: 154, width: 370, height: 52),
            CGRect(x: 16, y: 240, width: 370, height: 52)
        ])
        let title = try #require(host.view(withText: "Tasks"))
        #expect(host.allViews.contains { view in
            view.accessibility?.traits.contains(.isHeader) == true && (view === title || view.allDescendants.contains { $0 === title })
        })
        #expect(title.absoluteFrame.minX == 36)
        let foot = try #require(host.view(withText: "Details"))
        #expect(foot.absoluteFrame.minX == 36 && foot.absoluteFrame.minY == 296)
        guard case .text(let text) = foot.content else { Issue.record("Expected a footer"); return }
        #expect(text.font.size == 13)
        #expect(separators(host).count == 1)
    }

    @Test func controlsShareTheFormMinimumRowHeight() {
        let host = phone(Form {
            Toggle("Due", isOn: .constant(true))
            Picker("Sort", selection: Binding.constant(0)) { Text("Manual").tag(0) }
        })
        #expect(cells(host).map(\.frame.height) == [52, 52])
    }

    @Test func plainRowsHonorInsetsAndSeparatorTraits() throws {
        let host = phone(List {
            Text("Top").alignmentGuide(.listRowSeparatorLeading) { _ in 32 }
            Text("Middle").listRowSeparator(.hidden)
            Text("Bottom").listRowInsets(.leading, 8)
        }.listStyle(.plain))
        #expect(cells(host).map(\.absoluteFrame) == [
            CGRect(x: 0, y: 62, width: 402, height: 44),
            CGRect(x: 0, y: 106, width: 402, height: 44),
            CGRect(x: 0, y: 150, width: 402, height: 44)
        ])
        let line = try #require(separators(host).first)
        #expect(separators(host).count == 1 && line.minX == 48 && line.maxX == 402)
        #expect(host.view(withText: "Bottom")?.absoluteFrame.minX == 8)
    }

    @Test func landscapeUsesSafeEdgesAndUpdatesOnRotation() throws {
        let host = phone(NavigationStack { List { Text("Row") } }, width: 874, height: 402,
                         insets: EdgeInsets(leading: 62, bottom: 21, trailing: 62))
        let wide = try #require(cells(host).first)
        #expect(wide.absoluteFrame == CGRect(x: 62, y: 0, width: 750, height: 52))
        host.graph.setProposedSize(ProposedViewSize(width: 600, height: 402))
        host.flush()
        #expect(cells(host).first?.absoluteFrame == CGRect(x: 62, y: 0, width: 476, height: 52))
        host.graph.setProposedSize(ProposedViewSize(width: 402, height: 874))
        host.graph.setSafeAreaInsets(container: EdgeInsets(top: 62, bottom: 34), keyboard: EdgeInsets())
        host.flush()
        #expect(cells(host).first?.absoluteFrame == CGRect(x: 16, y: 62, width: 370, height: 52))
    }

    @Test func rtlLinkPutsDecorativeChevronOnTheLeft() throws {
        let host = phone(List {
            NavigationLink("Next") { Text("Detail") }
            Text("Last")
        }.environment(\.layoutDirection, .rightToLeft))
        let symbol = try #require(host.allViews.first { view in
            if case .image(let image) = view.content { return image.source == .system("chevron.left") }
            return false
        })
        #expect(symbol.accessibility?.isHidden == true)
        #expect(abs(symbol.absoluteFrame.midX - (36 + 35.0 / 6)) < 0.001)
        #expect(host.view(withText: "Next")?.absoluteFrame.maxX == 366)
        #expect(separators(host).first?.minX == 36 && separators(host).first?.maxX == 366)
    }

    @Test func dynamicRowsReplaceEmptyStateAndGrowWithTypeSize() throws {
        struct Screen: View {
            let rows: PhoneListRows
            var body: some View {
                List {
                    ForEach(rows.names, id: \.self) { Text($0) }
                }
                .overlay { if rows.names.isEmpty { Text("Empty") } }
                .dynamicTypeSize(.accessibility3)
                .environment(\.colorScheme, .dark)
            }
        }
        let rows = PhoneListRows()
        let host = phone(Screen(rows: rows))
        #expect(host.texts == ["Empty"] && cells(host).isEmpty)
        rows.names = ["One", "Two"]
        host.flush()
        #expect(host.texts == ["One", "Two"] && cells(host).count == 2)
        let cell = try #require(cells(host).first)
        #expect(cell.frame.height > 52)
        let card = try #require(cell.allDescendants.first { view in
            if case .color(let color) = view.content { return color.red == Float(28.0 / 255.0) }
            return false
        })
        #expect(card.frame.size == cell.frame.size)
        rows.names = ["Two"]
        host.flush()
        #expect(separators(host).isEmpty && cells(host).count == 1)
    }
}
