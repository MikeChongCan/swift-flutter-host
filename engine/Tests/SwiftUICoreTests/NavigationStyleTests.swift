import Foundation
import Observation
import Testing
import SwiftUIHeadless
@testable import _SwiftUICore

@MainActor @Suite(.serialized)
struct NavigationStyleTests {
    @Observable final class Model {
        var visibility = NavigationSplitViewVisibility.all
        var labelStyle = ToolbarLabelStyle.titleOnly
    }

    private struct Split: View {
        @Bindable var model: Model

        var body: some View {
            NavigationSplitView(columnVisibility: $model.visibility) {
                Text("Sidebar column").navigationSplitViewColumnWidth(180)
            } detail: {
                GeometryReader { proxy in Text("Detail width \(Int(proxy.size.width.rounded()))") }
            }
            .environment(\.horizontalSizeClass, .regular)
        }
    }

    private struct FramedSplitStyle: NavigationSplitViewStyle {
        func makeBody(configuration: Configuration) -> some View {
            VStack(spacing: 0) {
                Text("Custom split chrome")
                ProminentDetailNavigationSplitViewStyle().makeBody(configuration: configuration)
            }
        }
    }

    @Test func splitStylesChooseWhetherShowingTheSidebarChangesDetailWidth() throws {
        let size = CGSize(width: 800, height: 600)
        let balancedModel = Model()
        let balanced = TestHost(Split(model: balancedModel).navigationSplitViewStyle(.balanced), size: size, interfaceFamily: .phone)
        let balancedSize = try #require(detailWidth(in: balanced))
        #expect(balanced.texts.contains("Sidebar column"))
        #expect(balancedSize < 800)
        balancedModel.visibility = .detailOnly
        balanced.flush()
        balanced.finishAnimations()
        #expect(detailWidth(in: balanced) == 800)
        #expect(!balanced.texts.contains("Sidebar column"))

        let prominentModel = Model()
        let prominent = TestHost(Split(model: prominentModel).navigationSplitViewStyle(.prominentDetail), size: size, interfaceFamily: .phone)
        #expect(prominent.texts.contains("Sidebar column"))
        #expect(detailWidth(in: prominent) == 800)
        prominentModel.visibility = .detailOnly
        prominent.flush()
        prominent.finishAnimations()
        #expect(detailWidth(in: prominent) == 800)
        #expect(!prominent.texts.contains("Sidebar column"))
    }

    @Test func aCustomSplitStyleWrapsTheActualConfiguredColumns() {
        let host = TestHost(Split(model: Model()).navigationSplitViewStyle(FramedSplitStyle()),
                            size: CGSize(width: 800, height: 600), interfaceFamily: .phone)
        #expect(host.texts.contains("Custom split chrome"))
        #expect(host.texts.contains("Sidebar column"))
        #expect(detailWidth(in: host) == 800)
    }

    @Test func threeColumnVisibilitySelectsTheLeadingColumnsInProminentDetail() {
        let model = Model()
        let visibility = Binding(get: { model.visibility }, set: { model.visibility = $0 })
        let host = TestHost(NavigationSplitView(columnVisibility: visibility) {
            Text("Sidebar column")
        } content: {
            Text("Middle column")
        } detail: {
            Text("Detail column")
        }
        .navigationSplitViewStyle(.prominentDetail)
        .environment(\.horizontalSizeClass, .regular), size: CGSize(width: 800, height: 600), interfaceFamily: .phone)
        #expect(host.texts.contains("Sidebar column") && host.texts.contains("Middle column"))
        model.visibility = .doubleColumn
        host.flush()
        host.finishAnimations()
        #expect(!host.texts.contains("Sidebar column") && host.texts.contains("Middle column"))
        model.visibility = .detailOnly
        host.flush()
        host.finishAnimations()
        #expect(!host.texts.contains("Middle column") && host.texts.contains("Detail column"))
    }

    private func detailWidth(in host: TestHost) -> Int? {
        let prefix = "Detail width "
        return host.texts.lazy.filter { $0.hasPrefix(prefix) }.compactMap { Int($0.dropFirst(prefix.count)) }.first
    }

    private struct ToolbarProbe: View {
        @Environment(\.toolbarLabelStyle) private var style

        var body: some View {
            Label(style?.rawValue ?? "Missing toolbar scope", systemImage: "square.and.arrow.up")
        }
    }

    private struct ToolbarPage: View {
        @Environment(\.toolbarLabelStyle) private var style

        var body: some View {
            NavigationStack {
                Text(style == nil ? "Ordinary content" : "Unexpected toolbar scope")
                    .toolbar {
                        ToolbarItem(placement: .primaryAction) { Button {} label: { ToolbarProbe() } }
                    }
            }
        }
    }

    private func window<S: Scene>(from scene: S) throws -> WindowDescription {
        var descriptions: [WindowDescription] = []
        scene._collectWindows(into: &descriptions)
        return try #require(descriptions.first)
    }

    private func hasToolbarIcon(in host: TestHost) -> Bool {
        host.allViews.contains { view in
            if case .image(let image) = view.content, case .system("square.and.arrow.up") = image.source { return true }
            return false
        }
    }

    @Test func fixedToolbarStyleRendersTitlesOnThePhoneAndScopesTheEnvironment() throws {
        let fixed = try window(from: WindowGroup { ToolbarPage() }.windowToolbarLabelStyle(fixed: .titleOnly))
        let host = TestHost(interfaceFamily: .phone, graph: fixed.makeGraph)
        #expect(host.texts.contains("Ordinary content"))
        #expect(host.texts.contains("titleOnly"))
        #expect(!hasToolbarIcon(in: host))

        let defaultWindow = try window(from: WindowGroup { ToolbarPage() })
        let automatic = TestHost(interfaceFamily: .phone, graph: defaultWindow.makeGraph)
        #expect(hasToolbarIcon(in: automatic))
        #expect(!automatic.texts.contains("automatic"))
    }

    @Test func aBoundWindowToolbarStyleChangesTheActualHostedLabel() throws {
        let model = Model()
        let style = Binding(get: { model.labelStyle }, set: { model.labelStyle = $0 })
        let description = try window(from: WindowGroup { ToolbarPage() }.windowToolbarLabelStyle(style))
        let host = TestHost(graph: description.makeGraph)
        #expect(host.graph.windowToolbar.labelStyle == .titleOnly)
        #expect(host.texts.contains("titleOnly"))
        #expect(!hasToolbarIcon(in: host))

        let selection = try #require(host.graph.windowToolbar.labelStyleSelection)
        selection.wrappedValue = .titleAndIcon
        host.flush()
        #expect(model.labelStyle == .titleAndIcon)
        #expect(host.graph.windowToolbar.labelStyle == .titleAndIcon)
        #expect(host.texts.contains("titleAndIcon"))
        #expect(hasToolbarIcon(in: host))
    }
}
