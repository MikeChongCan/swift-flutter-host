import Foundation

/// Keep the editor in the page that owns the binding. In particular, filtering
/// the list must not replace the focused field or move it to another stack level.
struct _PhoneSearchable<Content: View>: View {
    let content: Content
    let text: Binding<String>
    let presented: Binding<Bool>?
    let prompt: String
    let placement: SearchFieldPlacement

    @Environment(\.self) private var environment
    @Environment(\.searchFocusRequest) private var externalFocus
    @Environment(\.searchScopes) private var scopes
    @Environment(\.searchSuggestions) private var suggestions
    @Environment(\.isEnabled) private var enabled
    @Environment(\.layoutDirection) private var direction
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var focused = false
    @State private var searching = false

    private var bottom: Bool { placement == .automatic || placement == .toolbar }
    private var active: Bool { presented?.wrappedValue ?? searching }
    private var rtl: Bool { direction == .rightToLeft }

    private func setActive(_ value: Bool) {
        if searching != value { searching = value }
        if let presented, presented.wrappedValue != value { presented.wrappedValue = value }
    }

    private func dismiss() {
        if !text.wrappedValue.isEmpty { text.wrappedValue = "" }
        focused = false
        setActive(false)
    }

    var body: some View {
        content
            .environment(\.isSearching, active)
            .environment(\.dismissSearch, DismissSearchAction(action: dismiss))
            .safeAreaInset(edge: bottom ? .bottom : .top, spacing: 0) {
                VStack(spacing: 0) {
                    if !bottom { bar }
                    if active, let scopes { scopes.padding(.horizontal, 16) }
                    if focused, let suggestions {
                        _SuggestionRows(suggestions: suggestions) { completion in
                            text.wrappedValue = completion
                            focused = false
                        }
                        .padding(.horizontal, 16)
                    }
                    if bottom { bar }
                }
                .background(_PhoneNavigationLevel.background, ignoresSafeAreaEdges: bottom ? .bottom : [])
                .offset(y: bottom ? 0 : -(environment[PhoneTitleOffset.self]?.value ?? 0))
            }
            .onChange(of: presented?.wrappedValue, initial: true) { _, value in
                if let value, focused != value { focused = value }
            }
    }

    private var bar: some View {
        HStack(spacing: 12) {
            if active && rtl { cancel }
            HStack(spacing: 6) {
                if !rtl { glass }
                if rtl && !text.wrappedValue.isEmpty { clear }
                editor
                if !rtl && !text.wrappedValue.isEmpty { clear }
                if rtl { glass }
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: max(48, 22 * typeSize._scale + 16))
            .background(Capsule().fill(Color.dynamic(Color.rgb(1, 1, 1), Color.rgb(0.16, 0.16, 0.17))))
            .contentShape(Capsule())
            .onTapGesture { if enabled { focused = true } }
            if active && !rtl { cancel }
        }
        .padding(.horizontal, bottom && !focused ? 28 : 8)
        .padding(.vertical, 8)
    }

    private var editor: some View {
        let request = FocusRequest(isFocused: { enabled && focused }, setFocused: { value in
            guard enabled || !value else { return }
            if focused != value { focused = value }
            if value { setActive(true) }
        })
        return _TextInput(text: text, prompt: prompt, kind: .field)
            .textFieldStyle(.plain)
            .environment(\.focusRequest, request.inside(externalFocus))
            .environment(\.submitTrigger, .search)
            .onSubmit(of: .search) { focused = false }
            .accessibilityLabel(prompt)
            .accessibilityAddTraits(.isSearchField)
            .frame(maxWidth: .infinity)
    }

    private var glass: some View {
        Image(systemName: "magnifyingglass")
            .font(.system(size: 20))
            .accessibilityHidden(true)
    }

    private var clear: some View {
        Button {
            text.wrappedValue = ""
            focused = true
        } label: {
            Image(systemName: "xmark.circle.fill")
                .font(.system(size: 20))
                .foregroundStyle(.secondary)
                .frame(width: 44, height: 44)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Clear")
    }

    private var cancel: some View {
        Button(action: dismiss) {
            Image(systemName: "xmark")
                .font(.system(size: 17))
                .frame(width: 38, height: 38)
                .background(Circle().fill(Color.dynamic(Color.rgb(1, 1, 1), Color.rgb(0.16, 0.16, 0.17))))
                .frame(width: 44, height: 44)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Cancel")
    }
}
