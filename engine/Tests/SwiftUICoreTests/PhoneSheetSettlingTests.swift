import Foundation
import SwiftUIHeadless
import Testing
@testable import _SwiftUICore

@MainActor
@Suite(.serialized)
struct PhoneSheetSettlingTests {
    enum Trigger: CaseIterable {
        case release, fling, binding
    }

    private let size = CGSize(width: 402, height: 874)
    private let safe = EdgeInsets(top: 62, bottom: 34)
    private let keyboard = EdgeInsets(bottom: 328)
    private static let pageGray = 0.93
    private static let customGray = 0.67
    private func mediumTop(in container: EdgeInsets) -> CGFloat {
        let height = (size.height - container.vertical) * 0.56 + container.bottom
        return size.height - 8 - height * (size.width - 16) / size.width
    }

    private struct Screen: View {
        @State var detent: PresentationDetent
        let custom: Bool

        var body: some View {
            Color(white: PhoneSheetSettlingTests.pageGray)
                .ignoresSafeArea()
                .sheet(isPresented: .constant(true)) {
                    Group {
                        if custom {
                            rows.scrollContentBackground(.hidden)
                                .presentationBackground { Color(white: PhoneSheetSettlingTests.customGray) }
                        } else {
                            rows
                        }
                    }
                    .presentationDetents([.medium, .large], selection: $detent)
                    .presentationDragIndicator(.hidden)
                    .interactiveDismissDisabled()
                }
        }

        private var rows: some View {
            List {
                Button("Select detent") {
                    withAnimation(.easeOut(duration: 0.22)) {
                        detent = detent == .medium ? .large : .medium
                    }
                }
                ForEach(0..<24) { index in Text("Item \(index)").frame(height: 44) }
            }
            .listStyle(.insetGrouped)
        }
    }

    @Test(arguments: Trigger.allCases, [false, true])
    func geometryAndMaterialFollowTheSettlingSheet(trigger: Trigger, expands: Bool) throws {
        try checkSettling(trigger: trigger, expands: expands, custom: false)
    }

    @Test(arguments: Trigger.allCases, [false, true])
    func customBackgroundFollowsTheSettlingSheet(trigger: Trigger, expands: Bool) throws {
        try checkSettling(trigger: trigger, expands: expands, custom: true)
    }

    @Test(arguments: [false, true])
    func keyboardExpansionAndContractionKeepTheSheetTogether(custom: Bool) throws {
        let host = makeHost(expands: true, custom: custom)
        let sheet = try #require(self.sheet(in: host))
        let medium = renderedRect(of: sheet).minY
        let keyboardContainer = EdgeInsets(top: safe.top)
        withAnimation(.easeOut(duration: 0.22)) {
            host.graph.setSafeAreaInsets(container: keyboardContainer, keyboard: keyboard)
        }
        host.flush()
        try checkFrames(host, sheet: sheet, start: medium, finish: safe.top,
                        medium: mediumTop(in: keyboardContainer), custom: custom)
        let scroll = try #require(sheet.allDescendants.lazy.compactMap { view -> ResolvedScrollView? in
            if case .scrollView(let scroll) = view.content { return scroll }
            return nil
        }.first)
        #expect(abs(scroll.indicatorInsets.bottom - keyboard.bottom) < 0.001)

        // While the keyboard pins the card at large, change the bound stop to
        // medium. Hiding the keyboard then releases it to that stop.
        host.tap("Select detent")
        host.finishAnimations()
        #expect(abs(renderedRect(of: sheet).minY - safe.top) < 0.001)
        withAnimation(.easeOut(duration: 0.22)) {
            host.graph.setSafeAreaInsets(container: safe, keyboard: EdgeInsets())
        }
        host.flush()
        try checkFrames(host, sheet: sheet, start: safe.top, finish: medium,
                        medium: mediumTop(in: safe), custom: custom)
    }

    @Test func theSheetContentCanStartAnAnimationWhileTheDetentSettles() throws {
        struct AnimatedContent: View {
            @State var detent = PresentationDetent.medium
            @State var dimmed = false

            var body: some View {
                Color.white.sheet(isPresented: .constant(true)) {
                    VStack {
                        Rectangle().fill(Color.green).frame(width: 60, height: 20).opacity(dimmed ? 0.4 : 1)
                        Button("Expand sheet") {
                            withAnimation(.linear(duration: 0.22)) { detent = .large }
                        }
                        Button("Animate content") {
                            withAnimation(.linear(duration: 0.22)) { dimmed.toggle() }
                        }
                    }
                    .presentationDetents([.medium, .large], selection: $detent)
                }
            }
        }
        let host = TestHost(AnimatedContent(), size: size, interfaceFamily: .phone)
        host.finishAnimations()
        let marker = try #require(host.allViews.first {
            if case .shape(let shape) = $0.content { return shape.fill == Color.green.resolve(in: EnvironmentValues()) }
            return false
        })
        let opacity = try #require(marker.superview)
        func currentOpacity() -> Double? {
            if case .effect(.opacity(let value)) = opacity.content { return value }
            return nil
        }
        #expect(currentOpacity() == 1)
        let sheet = try #require(self.sheet(in: host))
        let start = sheet.absoluteFrame.minY
        host.tap("Expand sheet")
        for _ in 0..<3 { host.advance(by: 1.0 / 60) }
        #expect(sheet.absoluteFrame.minY < start - 1 && sheet.absoluteFrame.minY > 1)
        host.tap("Animate content")
        #expect(currentOpacity() == 1)
        for frame in 1...14 {
            host.advance(by: 1.0 / 60)
            let expected = 1 - 0.6 * min(1, Double(frame) / 60 / 0.22)
            #expect(abs((currentOpacity() ?? 0) - expected) < 0.001)
        }
    }

    private func checkSettling(trigger: Trigger, expands: Bool, custom: Bool) throws {
        let host = makeHost(expands: expands, custom: custom)
        let sheet = try #require(self.sheet(in: host))
        let medium = mediumTop(in: safe)
        let finish = expands ? safe.top : medium
        let drag = try #require(sheet.node?.actions.sheetDrag)

        let direction: CGFloat = expands ? -1 : 1
        if trigger != .binding {
            drag.handle(.began, translation: 0, velocity: 0)
            // A slow release crosses the midpoint between its final move and
            // up events. A fling reaches the same stop by predicted travel.
            let distance: CGFloat = trigger == .release ? 170 : 70
            drag.handle(.moved, translation: direction * distance, velocity: 0)
            host.flush()
        }
        let start = renderedRect(of: sheet).minY
        switch trigger {
        case .release:
            drag.handle(.ended, translation: direction * 180, velocity: 0)
        case .fling:
            drag.handle(.ended, translation: direction * 70, velocity: direction * 850)
        case .binding:
            host.tap("Select detent")
        }
        host.flush()
        try checkFrames(host, sheet: sheet, start: start, finish: finish, medium: medium, custom: custom)
    }

    private func checkFrames(_ host: TestHost, sheet: HeadlessView, start: CGFloat,
                             finish: CGFloat, medium: CGFloat, custom: Bool) throws {
        let minY = min(start, finish)
        let maxY = max(start, finish)
        let solid = 242.0 / 255.0
        let glass = faceBrightnessOnGrayPage
        var tops: [CGFloat] = []
        var glassFrames: [Bool] = []
        var gaps: [CGFloat] = []
        var clipErrors: [CGFloat] = []
        var widthErrors: [CGFloat] = []
        var brightness: [Double] = []
        for frame in 0...24 {
            let rect = renderedRect(of: sheet)
            let gutter = (size.width - rect.width) / 2
            let clip = try #require(sheet.allDescendants.first {
                if case .effect(.clip) = $0.content { return true }
                return false
            })
            guard case .effect(.clip(let path)) = clip.content else { return }
            let surface = renderedRect(of: clip, local: path.boundingRect)
            gaps.append(size.height - gutter - surface.maxY)
            clipErrors.append(max(abs(surface.minX - rect.minX), abs(surface.maxX - rect.maxX),
                                  abs(surface.minY - rect.minY), abs(surface.maxY - rect.maxY)))
            let floating = (rect.minY - safe.top) / (medium - safe.top)
            widthErrors.append(gutter - 8 * floating)
            tops.append(rect.minY)
            glassFrames.append(sheet.node?.actions.sheetDrag?.glassRadius != nil)
            // Just inside the sheet and outside the inset list cards. The page
            // is flat, so the blurred backdrop and its source have the same color.
            let sample = CGPoint(x: surface.minX + 9, y: surface.minY + 108)
            brightness.append(surfaceBrightness(in: sheet, at: sample))
            if frame < 24 { host.advance(by: 1.0 / 60) }
        }

        #expect(tops.contains { minY + 1 < $0 && $0 < maxY - 1 }, "\(tops)")
        #expect(abs((tops.last ?? 0) - finish) < 0.001, "\(tops)")
        let orderedTops = finish < start ? tops.sorted(by: >) : tops.sorted()
        #expect(zip(tops, orderedTops).allSatisfy { abs($0 - $1) < 0.001 }, "\(tops)")
        #expect(gaps.allSatisfy { abs($0) < 0.001 }, "bottom gaps at 60 Hz: \(gaps)")
        #expect(clipErrors.allSatisfy { $0 < 0.001 }, "painted and hit-tested surface errors at 60 Hz: \(clipErrors)")
        #expect(widthErrors.allSatisfy { abs($0) < 0.001 }, "width and height sample different extents at 60 Hz: \(widthErrors)")
        if custom {
            #expect(!glassFrames.contains(true))
            #expect(brightness.allSatisfy { abs($0 - Self.customGray) < 0.005 }, "\(brightness)")
        } else {
            #expect(glassFrames.contains(true) && glassFrames.contains(false), "\(glassFrames)")
            #expect(zip(brightness, glassFrames).allSatisfy { abs($0 - ($1 ? glass : solid)) < 0.005 },
                    "surface brightness at 60 Hz: \(brightness)")
        }
        #expect(!host.graph.hasActiveAnimations)
    }

    private func makeHost(expands: Bool, custom: Bool) -> TestHost {
        let host = TestHost(size: size, interfaceFamily: .phone) { backend in
            let graph = ViewGraph(rootView: Screen(detent: expands ? .medium : .large, custom: custom), backend: backend)
            graph.setSafeAreaInsets(container: safe, keyboard: EdgeInsets())
            return graph
        }
        host.finishAnimations()
        return host
    }

    private func sheet(in host: TestHost) -> HeadlessView? {
        host.allViews.first { $0.node?.actions.sheetDrag != nil }
    }

    private func renderedRect(of view: HeadlessView, local: CGRect? = nil) -> CGRect {
        let local = local ?? CGRect(origin: .zero, size: view.frame.size)
        let min = scenePoint(local.origin, of: view)
        let max = scenePoint(CGPoint(x: local.maxX, y: local.maxY), of: view)
        return CGRect(x: min.x, y: min.y, width: max.x - min.x, height: max.y - min.y)
    }

    private func scenePoint(_ point: CGPoint, of view: HeadlessView) -> CGPoint {
        var point = point
        var current: HeadlessView? = view
        while let node = current, node.superview != nil {
            if case let .effect(.transform(offset, scale, _, anchor)) = node.content {
                let x = anchor.x * node.frame.width
                let y = anchor.y * node.frame.height
                point.x = (point.x - x) * scale.width + x + offset.width
                point.y = (point.y - y) * scale.height + y + offset.height
            }
            point.x += node.frame.minX + node.presentation.offset.width
            point.y += node.frame.minY + node.presentation.offset.height
            current = node.superview
        }
        return point
    }

    private var faceBrightnessOnGrayPage: Double { Self.pageGray * 0.8 * 0.48 + 0.52 }

    /// Red channel of the flat sheet ground, in backend paint order.
    private func surfaceBrightness(in sheet: HeadlessView, at sample: CGPoint) -> Double {
        var result = Self.pageGray * 0.8
        func paint(_ view: HeadlessView, opacity: Double) {
            var opacity = opacity * view.presentation.opacity
            if case .effect(.opacity(let local)) = view.content { opacity *= local }
            if renderedRect(of: view).contains(sample) {
                let fill: Color.Resolved?
                switch view.content {
                case .color(let color): fill = color
                case .shape(let shape): fill = shape.fill
                default: fill = nil
                }
                if let fill {
                    let alpha = opacity * Double(fill.opacity)
                    result = result * (1 - alpha) + Double(fill.red) * alpha
                }
            }
            for child in view.children { paint(child, opacity: opacity) }
        }
        paint(sheet, opacity: 1)
        return result
    }
}
