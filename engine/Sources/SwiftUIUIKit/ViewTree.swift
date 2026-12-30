import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif
@_spi(UIKit) import _SwiftUICore

@MainActor
func makeUIKitTree(_ view: UIView, revision: Int) -> AnyView {
    if view.isPlatformPlaced { view.layoutIfNeeded() }
    return AnyView(UIKitViewTree(view: view, revision: revision).id(ObjectIdentifier(view)))
}

struct UIKitViewTree: View {
    let view: UIView
    let revision: Int

    var body: some View {
        let layer = view.layer
        UIKitSurfaceLayout(fitsContent: view.hostingContent != nil) { contents }
            .background { UIKitLayerBackground(layer: layer, color: backgroundColor, revision: revision) }
            .overlay { UIKitLayerChildren(layer: layer, revision: revision) }
            .overlay {
                if !(view is UIScrollView) || view is UITextView {
                    UIKitSubviewFrames(views: view.drawingSubviews, origin: view.bounds.origin, revision: revision)
                }
            }
            .modifier(UIKitLayerFinish(layer: layer, revision: revision))
            .contentShape(Rectangle())
            .simultaneousGesture(view.pointerGesture(version: revision), isEnabled: view.gestureRecognizers?.isEmpty == false)
            .opacity(view.isHidden ? 0 : Double(min(1, max(0, view.alpha))))
            .allowsHitTesting(!view.isHidden && view.isUserInteractionEnabled && view.alpha > 0.01)
            .accessibilityHidden(view.isHidden || view.alpha <= 0.01)
            .accessibilityIdentifier(view.accessibilityIdentifier ?? "", isEnabled: view.accessibilityIdentifier != nil)
    }

    private var backgroundColor: Color? {
        guard let color = view.backgroundColor, color != .clear else { return nil }
        return Color(uiColor: color)
    }

    private var contents: AnyView {
        if let hosting = view.hostingContent {
            let content = AnyView(hosting().environment(\.uiKitHostingParent, view.hostingReference))
            return AnyView(_PlatformMeasuredView(content: content) { [weak view] measure in
                view?.installHostedMeasurement(measure) ?? {}
            })
        }
        if let texture = view.layer as? any _TextureLayer {
            return AnyView(_PlatformTextureView(layer: texture, version: revision))
        }
        switch view {
        case let label as UILabel:
            return AnyView(UIKitLabelContent(label: label, revision: revision))
        case let image as UIImageView:
            return AnyView(UIKitImageContent(view: image, revision: revision))
        case let button as UIButton:
            return AnyView(ButtonContent(button: button, version: revision))
        case let field as UITextField:
            return AnyView(UIKitTextFieldContent(field: field, revision: revision))
        case let textView as UITextView:
            return AnyView(UIKitTextViewContent(view: textView, revision: revision))
        case let scroll as UIScrollView:
            return AnyView(UIKitScrollContent(view: scroll, revision: revision))
        default:
            if view.drawsItself { note("UIView: custom drawing") }
            if let label = view.accessibilityLabel, !label.isEmpty {
                return AnyView(Color.clear.accessibilityLabel(label))
            }
            return AnyView(EmptyView())
        }
    }
}

private struct UIKitSurfaceLayout: Layout {
    let fitsContent: Bool

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        if fitsContent, let child = subviews.first { return child.sizeThatFits(proposal) }
        return proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: CGPoint(x: bounds.midX, y: bounds.midY), anchor: .center, proposal: ProposedViewSize(bounds.size))
    }
}

private struct UIKitSubviewFrames: View {
    let views: [UIView]
    let origin: CGPoint
    let revision: Int

    var body: some View {
        ZStack {
            ForEach(views, id: \.identity) { child in
                let frame = child.frame.offsetBy(dx: -origin.x, dy: -origin.y)
                UIKitViewTree(view: child, revision: revision)
                    .frame(width: max(0, frame.width), height: max(0, frame.height))
                    .position(x: frame.midX, y: frame.midY)
            }
        }
    }
}

private extension UIView {
    var identity: ObjectIdentifier { ObjectIdentifier(self) }
}

private struct UIKitLabelContent: View {
    let label: UILabel
    let revision: Int
    @Environment(\.layoutDirection) private var direction

    var body: some View {
        let alignment = label.textAlignment.swiftUI(direction)
        let position: Alignment = alignment == .leading ? .leading : alignment == .trailing ? .trailing : .center
        label.displayText
            .lineLimit(label.numberOfLines > 0 ? label.numberOfLines : nil)
            .multilineTextAlignment(alignment)
            .truncationMode(label.lineBreakMode == .byTruncatingHead ? .head : label.lineBreakMode == .byTruncatingMiddle ? .middle : .tail)
            .minimumScaleFactor(label.adjustsFontSizeToFitWidth ? max(0.01, label.minimumScaleFactor) : 1)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: position)
            .accessibilityLabel(label.accessibilityLabel ?? label.text ?? "")
    }
}

private struct UIKitImageContent: View {
    let view: UIImageView
    let revision: Int
    @Environment(\.layoutDirection) private var direction

    @ViewBuilder var body: some View {
        if let image = view.displayedImage {
            Group {
                switch view.contentMode {
                case .scaleAspectFit:
                    Image(uiImage: image).resizable().aspectRatio(contentMode: .fit)
                case .scaleAspectFill:
                    Image(uiImage: image).resizable().aspectRatio(contentMode: .fill).clipped()
                case .scaleToFill, .redraw:
                    Image(uiImage: image).resizable()
                default:
                    Image(uiImage: image)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
                }
            }
            .accessibilityLabel(view.accessibilityLabel ?? "")
            .accessibilityHidden(view.accessibilityLabel == nil)
        }
    }

    private var alignment: Alignment {
        let left: HorizontalAlignment = direction == .leftToRight ? .leading : .trailing
        let right: HorizontalAlignment = direction == .leftToRight ? .trailing : .leading
        return switch view.contentMode {
        case .top: .top
        case .bottom: .bottom
        case .left: Alignment(horizontal: left, vertical: .center)
        case .right: Alignment(horizontal: right, vertical: .center)
        case .topLeft: Alignment(horizontal: left, vertical: .top)
        case .topRight: Alignment(horizontal: right, vertical: .top)
        case .bottomLeft: Alignment(horizontal: left, vertical: .bottom)
        case .bottomRight: Alignment(horizontal: right, vertical: .bottom)
        default: .center
        }
    }
}

private struct UIKitScrollContent: View {
    let view: UIScrollView
    let revision: Int
    @State private var position = ScrollPosition()

    var body: some View {
        let contentSize = view.laidOutContentSize
        let inset = view.contentInset
        let size = CGSize(width: max(0, contentSize.width + inset.left + inset.right),
                          height: max(0, contentSize.height + inset.top + inset.bottom))
        let axes: Axis.Set = size.width > view.bounds.width
            ? (size.height > view.bounds.height ? [.horizontal, .vertical] : .horizontal)
            : .vertical
        ScrollView(axes) {
            UIKitSubviewFrames(views: view.drawingSubviews, origin: CGPoint(x: -inset.left, y: -inset.top), revision: revision)
                .frame(width: max(view.bounds.width, size.width), height: max(view.bounds.height, size.height))
        }
        .scrollDisabled(!view.isScrollEnabled)
        .scrollIndicators(view.showsVerticalScrollIndicator ? .automatic : .hidden, axes: .vertical)
        .scrollIndicators(view.showsHorizontalScrollIndicator ? .automatic : .hidden, axes: .horizontal)
        .onChange(of: view.scrollRequest, initial: true) {
            let offset = view.requestedContentOffset
            if view.animateScroll {
                withAnimation { position.scrollTo(point: CGPoint(x: offset.x + inset.left, y: offset.y + inset.top)) }
            } else {
                position.scrollTo(point: CGPoint(x: offset.x + inset.left, y: offset.y + inset.top))
            }
        }
        .scrollPosition($position)
        .onScrollGeometryChange(for: CGPoint.self, of: { $0.contentOffset }) { _, point in
            view.didScroll(to: CGPoint(x: point.x - inset.left, y: point.y - inset.top))
        }
    }
}

private struct UIKitLayerBackground: View {
    let layer: CALayer
    var color: Color? = nil
    let revision: Int
    var body: some View {
        if let color = layer.backgroundColor.flatMap(Color.init(uikitCGColor:)) ?? color {
            let shape = RoundedRectangle(cornerRadius: max(0, layer.cornerRadius), style: .circular).fill(color)
            Group {
                if layer.shadowOpacity > 0, let shadowColor = layer.shadowColor.flatMap(Color.init(uikitCGColor:)) {
                    shape.shadow(color: shadowColor.opacity(Double(min(1, layer.shadowOpacity))),
                                 radius: max(0, layer.shadowRadius), x: layer.shadowOffset.width, y: layer.shadowOffset.height)
                } else {
                    shape
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

private struct UIKitLayerChildren: View {
    let layer: CALayer
    let revision: Int
    var body: some View {
        ZStack {
            ForEach(layer.sublayers ?? [], id: \.identity) { child in
                UIKitLayerBackground(layer: child, revision: revision)
                    .overlay { UIKitLayerChildren(layer: child, revision: revision) }
                    .modifier(UIKitLayerFinish(layer: child, revision: revision))
                    .frame(width: max(0, child.frame.width), height: max(0, child.frame.height))
                    .position(x: child.frame.midX, y: child.frame.midY)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private extension CALayer {
    var identity: ObjectIdentifier { ObjectIdentifier(self) }
}

private struct UIKitLayerFinish: ViewModifier {
    let layer: CALayer
    let revision: Int

    @ViewBuilder func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: max(0, layer.cornerRadius), style: .circular)
        let drawing = content.overlay {
            if layer.borderWidth > 0, let color = layer.borderColor.flatMap(Color.init(uikitCGColor:)) {
                shape.strokeBorder(color, lineWidth: layer.borderWidth)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .opacity(layer.isHidden ? 0 : Double(max(0, min(1, layer.opacity))))
        if layer.masksToBounds { drawing.clipShape(shape) } else { drawing }
    }
}

extension Color {
    init?(uikitCGColor color: CGColor) {
        guard let components = color.components else { return nil }
        switch components.count {
        case 2: self.init(white: Double(components[0]), opacity: Double(components[1]))
        case 4: self.init(red: Double(components[0]), green: Double(components[1]), blue: Double(components[2]), opacity: Double(components[3]))
        default: note("CALayer: unsupported color space"); return nil
        }
    }
}
