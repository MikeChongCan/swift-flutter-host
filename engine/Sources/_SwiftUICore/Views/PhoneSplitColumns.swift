import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// A regular-width mobile window has no window toolbar. Each visible column
/// consumes its own title, toolbar and scroll preferences, like a stack level.
struct PhoneSplitColumns<Sidebar: View, Content: View, Detail: View>: View {
    let sidebar: Sidebar
    let content: Content?
    let detail: Detail
    let visibility: NavigationSplitViewVisibility
    let prominentDetail: Bool
    @State private var sidebarWidth: CGFloat?
    @State private var contentWidth: CGFloat?

    var body: some View {
        GeometryReader { proxy in
            let middle = content != nil && visibility != .detailOnly
            let leading = visibility != .detailOnly && !(middle && visibility == .doubleColumn)
            let available = max(0, proxy.size.width - (middle ? 1 : 0) - (leading ? 1 : 0))
            let side = leading ? min(max(0, sidebarWidth ?? 300), available / (middle ? 3 : 2)) : 0
            let remaining = available - side
            let column = middle ? min(max(0, contentWidth ?? remaining / 2), remaining) : 0
            let leadingColumns = HStack(spacing: 0) {
                if leading {
                    page(sidebar.environment(\.isSidebarColumn, true), width: side)
                        .onPreferenceChange(ColumnWidthKey.self) { sidebarWidth = $0 }
                    _SplitDivider()
                }
                if middle, let content {
                    page(content, width: column)
                        .onPreferenceChange(ColumnWidthKey.self) { contentWidth = $0 }
                    _SplitDivider()
                }
            }
            if prominentDetail {
                page(detail, width: proxy.size.width)
                    .overlay(alignment: .leading) {
                        leadingColumns.background(.background)
                    }
            } else {
                HStack(spacing: 0) {
                    leadingColumns
                    page(detail, width: remaining - column)
                }
            }
        }
    }

    private func page(_ column: some View, width: CGFloat) -> some View {
        _PhoneNavigationLevel(content: AnyView(column), pop: nil, inlineByDefault: false)
            .frame(width: width)
            .frame(maxHeight: .infinity)
            .clipped()
    }
}
