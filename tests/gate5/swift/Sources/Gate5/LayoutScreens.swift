import Foundation
#if GATE5_IOS
import SwiftUI
#else
import _SwiftUICore
#endif

/// Each scene uses the same view tree and frame markers in both hosts.
enum LayoutScreen: String, CaseIterable {
    case toolbar, controls, stackOfCards, notice, legend, poster, coverPicture, profile, editor, shortcuts
    case board, thumbnails, readout, schedule, feed, gallery, verticalGallery, byline, article, receipt
    case largeControls, twoPane, actionRail, directionalCard, alignedFields, shelf, adaptiveTray, footer, paddedPage, floatingChip
}

@MainActor
final class LayoutSamples {
    var frames: [String: [CGFloat]] = [:]

    func record(_ name: String, _ frame: CGRect) {
        func round(_ value: CGFloat) -> CGFloat { (value * 1000).rounded() / 1000 }
        frames[name] = [frame.minX, frame.minY, frame.width, frame.height].map(round)
    }
}

private extension View {
    func marker(_ name: String, _ samples: LayoutSamples) -> some View {
        background {
            #if GATE5_IOS
            Color.clear.onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { frame in
                samples.record(name, frame)
            }
            #else
            Color.clear.accessibilityIdentifier("gate5.\(name)")
            #endif
        }
    }
}

struct LayoutScreenView: View {
    let screen: LayoutScreen
    let samples: LayoutSamples
    @Environment(\.horizontalSizeClass) private var horizontal
    @Environment(\.verticalSizeClass) private var vertical
    @ScaledMetric(relativeTo: .body) private var rowHeight: CGFloat = 24
    @ScaledMetric(relativeTo: .title2) private var rowGap: CGFloat = 7

    var body: some View {
        content
            .marker("content", samples)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .marker("viewport", samples)
    }

    private func block(_ name: String, _ width: CGFloat? = nil, _ height: CGFloat? = nil) -> some View {
        Rectangle().fill(.gray).frame(width: width, height: height).marker(name, samples)
    }

    private func text(_ title: String, style: Font, marker name: String) -> some View {
        Text(title).font(style).marker(name, samples)
    }

    @ViewBuilder
    private var content: some View {
        switch screen {
        case .toolbar:
            HStack(spacing: 10) {
                block("logo", 28, 28)
                Spacer(minLength: 8)
                block("filter", 44, 24)
                block("compose", 35, 32)
            }.padding(.horizontal, 14).padding(.vertical, 9)
        case .controls:
            VStack(alignment: .trailing, spacing: 11) {
                block("header", 106, 28)
                block("button", 64, 32)
                block("note", 150, 18)
            }.frame(maxWidth: .infinity, alignment: .trailing).padding(17)
        case .stackOfCards:
            ZStack(alignment: .bottomTrailing) {
                block("cover", 196, 112)
                block("photo", 112, 64).padding(.trailing, 18)
                block("badge", 22, 13)
            }.padding(10)
        case .notice:
            block("notice", nil, 72)
                .overlay(alignment: .topTrailing) { block("dismiss", 32, 32).padding(7) }
                .overlay(alignment: .bottomLeading) { block("handle", 84, 7).padding(12) }
                .padding(.horizontal, 16)
        case .legend:
            VStack(alignment: .leading, spacing: 9) {
                block("swatch", 31, 24)
                block("caption", 98, 16)
            }
            .padding(EdgeInsets(top: 5, leading: 19, bottom: 11, trailing: 9))
            .background(alignment: .trailing) { block("accent", 4) }
        case .poster:
            block("media").aspectRatio(4 / 3, contentMode: .fit).frame(maxHeight: 180)
        case .coverPicture:
            block("media").aspectRatio(2, contentMode: .fill).frame(height: 166).clipped().padding(13)
        case .profile:
            HStack(spacing: 13) {
                block("avatar", 52, 52)
                block("details", nil, 38).frame(minWidth: 68, idealWidth: 210, maxWidth: 250).layoutPriority(1)
                block("action", nil, 36).frame(minWidth: 72, idealWidth: 100, maxWidth: 150)
            }.padding(16)
        case .editor:
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    block("tools", 70, 32)
                    block("selection", 40, 26)
                }.padding(7)
                VStack(alignment: .leading, spacing: 9) {
                    block("title", 132, 26)
                    block("page", nil, 112)
                }.layoutPriority(1)
            }.padding(13)
        case .shortcuts:
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 20) {
                    block("long-one", 170, 34)
                    block("long-two", 170, 34)
                }
                VStack(alignment: .leading, spacing: 9) {
                    block("short-one", 105, 34)
                    block("short-two", 110, 34)
                }
            }.padding(.horizontal, 20)
        case .board:
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: 9)], alignment: .leading, spacing: 7) {
                ForEach(0..<5) { i in block("tile-\(i)", nil, CGFloat(40 + i * 4)) }
            }.padding(13)
        case .thumbnails:
            LazyVGrid(columns: [GridItem(.fixed(54), spacing: 13), GridItem(.flexible(minimum: 80))], spacing: 11) {
                block("first-image", nil, 46)
                block("first-summary", nil, 29)
                block("second-image", nil, 54)
                block("second-summary", nil, 32)
            }.padding(15)
        case .readout:
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 7) {
                GridRow {
                    block("label", 75, 21)
                    block("value", 60, 30)
                }
                block("rule", nil, 2).gridCellUnsizedAxes(.horizontal)
                GridRow { block("chart", 160, 44).gridCellColumns(2) }
            }.padding(12)
        case .schedule:
            Grid(alignment: .top, horizontalSpacing: 16, verticalSpacing: 9) {
                GridRow {
                    block("hour", 50, 21).gridColumnAlignment(.trailing)
                    block("event", 154, 33)
                }
                GridRow {
                    block("minute", 19, 21)
                    block("detail", 80, 18).gridCellAnchor(.topLeading)
                }
            }.padding(12)
        case .feed:
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    block("opening", nil, 45)
                    block("story", nil, 88)
                    block("address", 110, 26)
                }.padding(12)
            }.frame(height: 180)
        case .gallery:
            ScrollView(.horizontal) {
                HStack(spacing: 14) {
                    block("thumbnail", 145, 82)
                    block("preview", 145, 58)
                }.padding(12)
            }.frame(height: 112)
        case .verticalGallery:
            ScrollView {
                VStack(spacing: 12) {
                    block("portrait", 130, 62)
                    block("landscape", 206, 57)
                }
            }.frame(height: 163).padding(.horizontal, 18)
        case .byline:
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                text("Field", style: .title2, marker: "title")
                text("notes", style: .body, marker: "subtitle")
                text("1", style: .caption, marker: "index")
            }.padding(14)
        case .article:
            VStack(alignment: .leading, spacing: 8) {
                text("North", style: .title2, marker: "title")
                Text("The path runs past the old bridge and beside the field.")
                    .lineLimit(3)
                    .marker("paragraph", samples)
                block("divider", nil, 1)
            }.padding(16)
        case .receipt:
            VStack(alignment: .leading, spacing: 9) {
                text("Total", style: .headline, marker: "title")
                Text("7\n8").font(.body.monospacedDigit()).fixedSize().marker("amount", samples)
                Text("Paid").font(.footnote).lineLimit(2, reservesSpace: true).marker("status", samples)
            }.padding(15)
        case .largeControls:
            VStack(alignment: .leading, spacing: rowGap) {
                text("Scale", style: .body, marker: "title")
                block("selection", 80, rowHeight)
                block("confirm", 100, rowHeight)
            }.padding(12)
        case .twoPane:
            HStack(alignment: .top, spacing: 15) {
                if horizontal == .regular { block("sidebar", 190, 144) }
                VStack(alignment: .leading, spacing: 6) {
                    block("top", nil, 36)
                    block("detail", nil, 100)
                }
            }.padding(16)
        case .actionRail:
            let layout = vertical == .compact ? AnyLayout(HStackLayout(spacing: 8)) : AnyLayout(VStackLayout(spacing: 8))
            layout {
                block("play", 42, 39)
                block("pause", 42, 39)
                block("stop", 42, 39)
            }.padding(9)
        case .directionalCard:
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 7) {
                    block("leading", 46, 21)
                    block("trailing", 62, 29)
                }.environment(\.layoutDirection, .rightToLeft)
                HStack(spacing: 7) {
                    block("physical-left", 60, 29)
                    block("physical-right", 46, 21)
                }.environment(\.layoutDirection, .leftToRight)
            }.padding(16)
        case .alignedFields:
            VStack(alignment: .leading, spacing: 8) {
                block("title", 125, 24).alignmentGuide(.leading) { _ in -14 }
                block("summary", 142, 18)
                block("action", 40, 29).alignmentGuide(.leading) { _ in 8 }
            }.padding(12)
        case .shelf:
            ShelfLayout {
                block("first", 42, 32)
                block("second", 70, 44)
            }.padding(16)
        case .adaptiveTray:
            let layout = horizontal == .compact
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 7))
                : AnyLayout(HStackLayout(alignment: .top, spacing: 13))
            layout {
                block("palette", 117, 47)
                block("preview", 156, 75)
            }.padding(18)
        case .footer:
            block("sheet")
                .safeAreaInset(edge: .bottom, spacing: 11) { block("bar", nil, 48) }
                .frame(height: 174)
        case .paddedPage:
            GeometryReader { _ in
                block("page").padding(.vertical, 9)
            }.safeAreaPadding(.horizontal, 14).frame(height: 104)
        case .floatingChip:
            block("page", nil, 63)
                .overlay(alignment: .bottomTrailing) {
                    block("chip", 42, 22).offset(x: 8, y: 9)
                }.padding(14)
        }
    }
}

private struct ShelfLayout: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        CGSize(width: 170, height: 56)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let gap: CGFloat = subviews.layoutDirection == .rightToLeft ? 22 : 8
        var x = bounds.minX
        for child in subviews {
            child.place(at: CGPoint(x: x, y: bounds.minY + 6), proposal: .unspecified)
            x += child.sizeThatFits(.unspecified).width + gap
        }
    }
}
