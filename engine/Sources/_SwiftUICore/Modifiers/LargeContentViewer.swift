import Foundation

extension View {
    public func accessibilityShowsLargeContentViewer() -> some View {
        accessibilityShowsLargeContentViewer { self }
    }

    public func accessibilityShowsLargeContentViewer<Large: View>(@ViewBuilder _ largeContentView: @escaping () -> Large) -> some View {
        modifier(LargeContentViewer(preview: largeContentView))
    }
}

/// Use the existing hold recognizer so that moving away, cancellation and release all hide the preview.
private struct LargeContentViewer<Preview: View>: ViewModifier {
    let preview: () -> Preview
    @Environment(\.dynamicTypeSize) private var size
    @State private var visible = false

    @ViewBuilder func body(content: Content) -> some View {
        if size.isAccessibilitySize {
            content.onLongPressGesture(perform: { visible = true }, onPressingChanged: { down in
                if !down { visible = false }
            })
            .overlay {
                if visible {
                    preview()
                        .dynamicTypeSize(.accessibility4)
                        .fixedSize()
                        .padding(16)
                        .foregroundStyle(Color.white)
                        .background(Color.black.opacity(0.9), in: RoundedRectangle(cornerRadius: 16))
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
        } else { content }
    }
}
