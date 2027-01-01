import Foundation

/// Keep the editor in the page that owns the binding. In particular, filtering
/// the list must not replace the focused field or move it to another stack level.
struct _PhoneSearchable<Content: View>: View {
    let content: Content
    let text: Binding<String>
    let presented: Binding<Bool>?
    let prompt: String
    let placement: SearchFieldPlacement
    var tokens: SearchTokens? = nil

    @Environment(\.self) private var environment
    @Environment(\.searchFocusRequest) private var externalFocus
    @Environment(\.searchScopes) private var scopes
    @Environment(\.searchSuggestions) private var suggestions
    @Environment(\.searchSelectionBinding) private var selection
    @Environment(\.searchToolbarBehavior) private var toolbarBehavior
    @Environment(\.searchPresentationToolbarBehavior) private var presentationToolbarBehavior
    @Environment(\.isEnabled) private var enabled
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var focused = false
    @State private var searching = false
    @State private var tabRoute: TabSearchRoute?
    @State private var drawerOffset: CGFloat = 0
    @State private var toolbarToken = SearchHostToken()
    @State private var preferredToolbarPlacement: ToolbarItemPlacement?

    private var toolbarPlacement: ToolbarItemPlacement? {
        guard environment.phoneBarMode != nil || environment.navigationContext != nil || environment.isPhoneSheet || environment.isPhoneCover
        else { return nil }
        return environment._phoneToolbarSearchPlacement ?? preferredToolbarPlacement ?? (placement == .toolbarPrincipal ? .principal : nil)
    }
    private var bottom: Bool { toolbarPlacement.map { $0 == .bottomBar } ?? (placement == .automatic || placement == .toolbar) }
    private var active: Bool { presented?.wrappedValue ?? searching }
    private var expanded: Bool { active || focused || externalFocus?.isFocused() == true }
    private var usesPrincipalSlot: Bool { toolbarPlacement == .principal }
    private var showsDrawer: Bool {
        expanded || placement.kind != .navigationBarDrawer || placement.drawerDisplayMode == .always || drawerOffset <= 8
    }

    private func setActive(_ value: Bool) {
        if searching != value { searching = value }
        if let presented, presented.wrappedValue != value { presented.wrappedValue = value }
    }

    private func dismiss() {
        if !text.wrappedValue.isEmpty { text.wrappedValue = "" }
        tokens?.clear()
        focused = false
        externalFocus?.setFocused(false, FocusRequest.Memory())
        setActive(false)
    }

    var body: some View {
        content
            .environment(\.isSearching, active)
            .environment(\.dismissSearch, DismissSearchAction(action: dismiss))
            .safeAreaInset(edge: bottom ? .bottom : .top, spacing: 0) {
              if tabRoute?.showsInSelectedTab != false {
                VStack(spacing: 0) {
                    if !bottom && !usesPrincipalSlot && showsDrawer { bar }
                    if let scopes, scopes.isShown(active: active, hasText: !text.wrappedValue.isEmpty) {
                        scopes.view.padding(.horizontal, 16)
                    }
                    if focused, let tokens { tokens.suggestions().padding(.horizontal, 16) }
                    if focused, let suggestions {
                        _SuggestionRows(suggestions: suggestions, completeToken: tokens?.complete) { completion in
                            text.wrappedValue = completion
                            focused = false
                        }
                        .padding(.horizontal, 16)
                    }
                    if bottom && toolbarPlacement == nil { bar }
                }
                // Bottom search floats over the scrolling content. Only the
                // navigation drawer needs a surface behind the whole inset.
                .background {
                    if !bottom {
                        _PhoneNavigationLevel.pageBackground(grouped: false, sheet: environment.isPhoneSheet,
                                                             custom: environment.hasCustomSheetBackground,
                                                             glass: environment.phoneSheetGlass)
                    }
                }
                .offset(y: bottom ? 0 : -(environment[PhoneTitleOffset.self]?.value ?? 0))
              }
            }
            .modifier(ScrollOffsetObserver<ScrollOffsetKey> { value in
                let offset = value ?? 0
                if placement.kind == .navigationBarDrawer && drawerOffset != offset { drawerOffset = offset }
            })
            .onPreferenceChange(TabSearchRouteKey.self) { selectedTabChanged($0) }
            .onPreferenceChange(PhoneToolbarSearchPlacement.self) { preferredToolbarPlacement = $0 }
            .transformPreference(TabSearchRouteKey.self) { $0 = nil }
            .transformPreference(ToolbarItemsKey.self) { items in
                if let toolbarPlacement, tabRoute?.showsInSelectedTab != false {
                    var entry = ToolbarEntry(id: "search.\(ObjectIdentifier(toolbarToken))", placement: toolbarPlacement,
                                             content: AnyView(bar), environment: environment, button: nil)
                    entry.isPhoneToolbarSearch = true
                    items.append(entry)
                }
            }
            .preference(key: PhoneSearchPresentationKey.self, value: PhoneSearchPresentation(
                hiddenToolbar: active && presentationToolbarBehavior == .automatic ? (bottom ? .bottom : .top) : nil,
                minimizesNavigationBar: usesPrincipalSlot && !expanded))
            ._unsupported(placement == .toolbarPrincipal && toolbarPlacement == nil, "searchable toolbarPrincipal outside phone navigation chrome")
            ._unsupported(selection?.wrappedValue?.isMultipleRanges == true, "searchSelection multiple ranges")
            .onChange(of: presented?.wrappedValue, initial: true) { _, value in
                if let value, focused != value { focused = value }
            }
    }

    private func selectedTabChanged(_ route: TabSearchRoute?) {
        let previous = tabRoute
        guard previous != route else { return }
        tabRoute = route
        if route?.showsInSelectedTab == false {
            if active || focused { dismiss() }
        } else if let route, route.hasSearchTab && route.activation == .searchTabSelection {
            setActive(true)
            focused = true
        } else if let previous, previous.selected != route?.selected {
            dismiss()
        }
    }

    private var bar: some View {
        HStack(spacing: 12) {
            if bottom && toolbarBehavior == .minimize && !expanded {
                Spacer(minLength: 0)
                Button {
                    setActive(true)
                    focused = true
                } label: {
                    glass
                        .frame(width: PhoneMetrics.Bar.searchHeight, height: PhoneMetrics.Bar.searchHeight)
                        .modifier(SearchInputClip(shape: environment._textInputBorderShape.explicit))
                        .background { searchChrome }
                        .contentShape(searchHitShape)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(prompt)
            } else {
                HStack(spacing: PhoneMetrics.Bar.promptGap) {
                    glass
                    if let tokens { tokens.chips().frame(maxWidth: 110) }
                    editor
                    if !text.wrappedValue.isEmpty { clear }
                }
                .padding(.horizontal, PhoneMetrics.Bar.searchInset)
                .frame(maxWidth: .infinity, minHeight: max(PhoneMetrics.Bar.searchHeight, 22 * typeSize._scale + 16))
                .modifier(SearchInputClip(shape: environment._textInputBorderShape.explicit))
                .background { searchChrome }
                .contentShape(searchHitShape)
                .onTapGesture { if enabled { focused = true } }
                if active { cancel }
            }
        }
        .padding(.horizontal, bottom && !focused ? PhoneMetrics.Bar.searchMargin : PhoneMetrics.Bar.searchGap)
        .modifier(PhoneSearchPadding(bottom: bottom, usesBottomToolbar: toolbarPlacement == .bottomBar))
    }

    private var searchHitShape: SearchInputHitShape {
        SearchInputHitShape(border: environment._textInputBorderShape.explicit)
    }

    @ViewBuilder private var searchChrome: some View {
        if let shape = environment._textInputBorderShape.explicit, shape != .capsule {
            let lineWidth = PhoneMetrics.Bar.hairline
            shape.fill(PhoneMetrics.Bar.searchFace)
                .overlay(shape.inset(by: lineWidth / 2).stroke(PhoneMetrics.Bar.contour(1), lineWidth: lineWidth))
                .allowsHitTesting(false)
        } else {
            PhoneBarCapsule(fill: PhoneMetrics.Bar.searchFace)
        }
    }

    private var editor: some View {
        let request = FocusRequest(isFocused: { enabled && focused }, setFocused: { value in
            guard enabled || !value else { return }
            if focused != value { focused = value }
            if value { setActive(true) }
        })
        return _TextInput(text: text, prompt: prompt, kind: .field, selection: selection)
            .textFieldStyle(.plain)
            .textInputBorderShape(.automatic)
            .environment(\.focusRequest, request.inside(externalFocus))
            .environment(\.submitTrigger, .search)
            .onSubmit(of: .search) { focused = false }
            .accessibilityLabel(prompt)
            .accessibilityAddTraits(.isSearchField)
            .frame(maxWidth: .infinity)
    }

    private var glass: some View {
        Image(systemName: "magnifyingglass")
            .resizable()
            .font(.system(size: 17))
            .frame(width: PhoneMetrics.Bar.magnifier.width, height: PhoneMetrics.Bar.magnifier.height)
            .offset(y: -PhoneMetrics.Bar.magnifierLift)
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

struct PhoneSearchPresentation: Equatable {
    enum Placement: Equatable { case top, bottom }
    var hiddenToolbar: Placement?
    var minimizesNavigationBar: Bool
}

enum PhoneSearchPresentationKey: PreferenceKey {
    static let defaultValue: PhoneSearchPresentation? = nil
    static func reduce(value: inout PhoneSearchPresentation?, nextValue: () -> PhoneSearchPresentation?) {
        if value == nil { value = nextValue() }
    }
}

/// The resting capsule has the same outer margin below as at either side.
/// The host has already excluded the home indicator from its proposal.
private struct PhoneSearchPadding: ViewModifier {
    let bottom: Bool
    let usesBottomToolbar: Bool
    typealias Body = Never

    static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs,
                          body: @escaping @MainActor (_ViewInputs) -> _ViewOutputs) -> _ViewOutputs {
        unowned let host = inputs.host
        return inputs.makeUnaryLayout(component: "searchPadding", body: body) { child, path in
            // The bottom toolbar already supplies its own clearance. A
            // standalone search inset supplies the clearance for itself.
            if modifier.value.usesBottomToolbar {
                return PaddingComputer(insets: EdgeInsets(), child: child, path: path, tracer: inputs.tracer)
            }
            let safe = host.safeAreas.value
            let gap = PhoneMetrics.Bar.searchGap
            let resting = modifier.value.bottom && safe.keyboard.bottom <= safe.container.bottom
            let lower = resting ? PhoneMetrics.Bar.searchMargin - safe.container.bottom : gap
            return PaddingComputer(insets: EdgeInsets(top: gap, bottom: lower), child: child,
                                   path: path, tracer: inputs.tracer)
        }
    }
}
