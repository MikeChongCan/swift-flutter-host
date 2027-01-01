import Foundation
import Observation
import SwiftUIHeadless
import Testing
@testable import _SwiftUICore

@MainActor
@Suite(.serialized)
struct PresentationStateTests {
    @Observable fileprivate final class Record {
        var title = "Original"
        var tick = 0
        var item: Item?
        var confirmed: String?
    }

    fileprivate struct Item: Identifiable {
        let id = 1
        let title: String
    }

    // The seed intentionally exists only in State. A second stored copy of
    // the title would make ordinary view comparison notice the change.
    private struct Draft: View {
        @State private var title: String
        @Environment(\.dismiss) private var dismiss

        init(_ title: String) { _title = State(initialValue: title) }

        var body: some View {
            VStack {
                TextField("Title", text: $title)
                Button("Close") { dismiss() }
            }
        }
    }

    enum Route: CaseIterable {
        case sheet, itemSheet, cover, itemCover, popover, itemPopover
        case destination, itemDestination, link
    }

    private struct Page: View {
        @Bindable var record: Record
        let route: Route
        @State private var open = false
        @State private var key: Int?

        var body: some View {
            let title = record.title
            VStack {
                Text("Tick \(record.tick)")
                switch route {
                case .sheet:
                    Button("Open") { open = true }.sheet(isPresented: $open) { Draft(title) }
                case .itemSheet:
                    Button("Open") { record.item = Item(title: title) }.sheet(item: $record.item) { Draft($0.title) }
                case .cover:
                    Button("Open") { open = true }.fullScreenCover(isPresented: $open) { Draft(title) }
                case .itemCover:
                    Button("Open") { record.item = Item(title: title) }.fullScreenCover(item: $record.item) { Draft($0.title) }
                case .popover:
                    Button("Open") { open = true }.popover(isPresented: $open) { Draft(title) }
                case .itemPopover:
                    Button("Open") { record.item = Item(title: title) }.popover(item: $record.item) { Draft($0.title) }
                case .destination:
                    NavigationStack {
                        Button("Open") { open = true }.navigationDestination(isPresented: $open) { Draft(title) }
                    }
                case .itemDestination:
                    NavigationStack {
                        Button("Open") { key = 1 }.navigationDestination(item: $key) { _ in Draft(title) }
                    }
                case .link:
                    NavigationStack {
                        NavigationLink("Open", value: 1).navigationDestination(for: Int.self) { _ in Draft(title) }
                    }
                }
            }
        }
    }

    private func drafts(_ host: TestHost) -> [String] {
        host.allViews.compactMap {
            if case .textField(let field) = $0.content { return field.text }
            return nil
        }
    }

    @Test(arguments: Route.allCases, [InterfaceFamily.phone, .desktop])
    func reopeningSeedsTheLatestExternalValue(route: Route, family: InterfaceFamily) throws {
        let record = Record()
        let host = TestHost(Page(record: record, route: route), size: CGSize(width: 402, height: 874), interfaceFamily: family)
        host.tap("Open")
        host.finishAnimations()
        try #require(drafts(host) == ["Original"])
        host.type("Uncommitted")
        record.title = "Saved"
        host.flush()
        host.finishAnimations()
        #expect(drafts(host) == ["Uncommitted"])
        try #require(host.texts.contains("Close"))
        host.tap("Close")
        host.finishAnimations()
        try #require(drafts(host).isEmpty)
        try #require(host.texts.contains("Open"))
        host.tap("Open")
        host.finishAnimations()
        #expect(drafts(host) == ["Saved"])
    }

    @Test(arguments: [Route.itemSheet, .itemCover, .itemPopover], [false, true])
    func nextItemRequestedDuringDismissalStartsANewDraft(route: Route, stillOpening: Bool) throws {
        let record = Record()
        let host = TestHost(Page(record: record, route: route), size: CGSize(width: 402, height: 874), interfaceFamily: .phone)
        host.tap("Open")
        if stillOpening { host.advance(by: 0.1) } else { host.finishAnimations() }
        try #require(drafts(host) == ["Original"])
        host.type("Leaving")
        host.tap("Close")
        try #require(record.item == nil)
        host.advance(by: 0.05)
        record.item = Item(title: "Saved")
        host.flush()
        if route == .itemSheet && !stillOpening { #expect(drafts(host) == ["Leaving"]) }
        host.finishAnimations()
        try #require(drafts(host) == ["Saved"])
        host.tap("Close")
        host.finishAnimations()
        #expect(record.item == nil)
        #expect(drafts(host).isEmpty)
    }

    @Test(arguments: [Route.sheet, .itemSheet])
    func openSheetKeepsUserInputAcrossParentUpdatesAndRotation(route: Route) throws {
        let record = Record()
        let host = TestHost(Page(record: record, route: route), size: CGSize(width: 402, height: 874), interfaceFamily: .phone)
        host.tap("Open")
        host.finishAnimations()
        try #require(drafts(host) == ["Original"])
        host.type("In progress")
        record.tick += 1
        host.flush()
        #expect(host.texts.contains("Tick 1"))
        #expect(drafts(host) == ["In progress"])
        host.graph.setSafeAreaInsets(container: EdgeInsets(leading: 59, trailing: 59), keyboard: EdgeInsets())
        host.resize(to: CGSize(width: 874, height: 402))
        host.finishAnimations()
        try #require(drafts(host) == ["In progress"])
        host.type("Still editing")
        record.tick += 1
        host.graph.setSafeAreaInsets(container: EdgeInsets(top: 62, bottom: 34), keyboard: EdgeInsets())
        host.resize(to: CGSize(width: 402, height: 874))
        host.finishAnimations()
        #expect(host.texts.contains("Tick 2"))
        #expect(drafts(host) == ["Still editing"])
    }

    @Test(arguments: [false, true], [InterfaceFamily.phone, .desktop])
    func reopenedDialogUsesTheNewMessageAndAction(confirmation: Bool, family: InterfaceFamily) throws {
        struct Prompt: View {
            let record: Record
            let confirmation: Bool
            @State private var open = false

            func actions(_ item: Item) -> some View {
                Group {
                    Button("Use") { record.confirmed = item.title }
                    Button("Close", role: .cancel) {}
                }
            }

            var body: some View {
                let item = Item(title: record.title)
                let button = Button("Open") { open = true }
                if confirmation {
                    button.confirmationDialog("Confirm", isPresented: $open, presenting: item, actions: actions) { Text($0.title) }
                } else {
                    button.alert("Confirm", isPresented: $open, presenting: item, actions: actions) { Text($0.title) }
                }
            }
        }
        let record = Record()
        let host = TestHost(Prompt(record: record, confirmation: confirmation), size: CGSize(width: 402, height: 874), interfaceFamily: family)
        host.tap("Open")
        host.finishAnimations()
        try #require(host.texts.contains("Original"))
        record.title = "Saved"
        host.flush()
        try #require(host.texts.contains("Close"))
        host.tap("Close")
        host.finishAnimations()
        try #require(!host.texts.contains("Use"))
        host.tap("Open")
        host.finishAnimations()
        #expect(host.texts.contains("Saved"))
        #expect(!host.texts.contains("Original"))
        try #require(host.texts.contains("Use"))
        host.tap("Use")
        #expect(record.confirmed == "Saved")
    }
}
