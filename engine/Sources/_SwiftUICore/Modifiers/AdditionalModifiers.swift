import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

// Modifiers that are platform hints or iOS/visionOS-oriented on macOS are accepted without effect;
// the ones with visible behavior on macOS (inspector, onOpenURL, backgroundStyle, ...) are
// implemented.

public enum SymbolVariableValueMode: Hashable, Sendable { case color, draw }
public enum SymbolColorRenderingMode: Hashable, Sendable { case flat, gradient }

private struct SymbolVariableValueModeKey: EnvironmentKey { static let defaultValue: SymbolVariableValueMode? = nil }
private struct SymbolColorRenderingModeKey: EnvironmentKey { static let defaultValue: SymbolColorRenderingMode? = nil }

extension EnvironmentValues {
    public var symbolVariableValueMode: SymbolVariableValueMode? {
        get { self[SymbolVariableValueModeKey.self] }
        set { self[SymbolVariableValueModeKey.self] = newValue }
    }
    public var symbolColorRenderingMode: SymbolColorRenderingMode? {
        get { self[SymbolColorRenderingModeKey.self] }
        set { self[SymbolColorRenderingModeKey.self] = newValue }
    }
}
public enum ContentMarginPlacement: Sendable { case automatic, scrollContent, scrollIndicators }
public enum HoverEffect: Sendable { case automatic, highlight, lift }
public enum BadgeProminence: Sendable { case standard, increased, decreased }
/// The shape of bordered buttons' bezels.
public struct ButtonBorderShape: Hashable, Sendable {
    public enum _Kind: Hashable, Sendable { case automatic, capsule, circle, roundedRectangle(CGFloat?) }
    public let _kind: _Kind
    public static let automatic = ButtonBorderShape(_kind: .automatic)
    public static let capsule = ButtonBorderShape(_kind: .capsule)
    public static let circle = ButtonBorderShape(_kind: .circle)
    public static let roundedRectangle = ButtonBorderShape(_kind: .roundedRectangle(nil))
    public static func roundedRectangle(radius: CGFloat) -> ButtonBorderShape { ButtonBorderShape(_kind: .roundedRectangle(radius)) }
}

/// How buttons size themselves (`.flexible` fills the proposed width).
public struct ButtonSizing: Hashable, Sendable {
    let value: Int
    public static let automatic = ButtonSizing(value: 0)
    public static let flexible = ButtonSizing(value: 1)
    public static let fitted = ButtonSizing(value: 2)
}

struct ButtonBorderShapeKey: EnvironmentKey { static let defaultValue = ButtonBorderShape.automatic }
struct ButtonSizingKey: EnvironmentKey { static let defaultValue = ButtonSizing.automatic }

extension EnvironmentValues {
    public var buttonBorderShape: ButtonBorderShape {
        get { self[ButtonBorderShapeKey.self] }
        set { self[ButtonBorderShapeKey.self] = newValue }
    }
    public var buttonSizing: ButtonSizing {
        get { self[ButtonSizingKey.self] }
        set { self[ButtonSizingKey.self] = newValue }
    }
}
public enum ButtonRepeatBehavior: Sendable { case automatic, enabled, disabled }
public enum SpringLoadingBehavior: Sendable { case automatic, enabled, disabled }
public typealias TextScale = Text.Scale
public enum Prominence: Sendable { case standard, increased }
public enum InspectorPlacement: Sendable { case automatic }

extension View {
    public func typesettingLanguage(_ language: Locale.Language, isEnabled: Bool = true) -> some View {
        typesettingLanguage(.explicit(language), isEnabled: isEnabled)
    }
    public func labelsVisibility(_ visibility: Visibility) -> some View { environment(\.labelsHidden, visibility == .hidden) }
    public func allowsTightening(_ flag: Bool) -> some View { environment(\.allowsTightening, flag) }
    /// Which external URLs and activities the containing window handles when it is open.
    public func handlesExternalEvents(preferring: Set<String>, allowing: Set<String>) -> some View {
        _windowConfiguration { $0.externalEvents = ExternalEventConditions(preferred: preferring, allowed: allowing) }
    }

    /// Advertises an `NSUserActivity` (Handoff, Spotlight) while the view is shown and active;
    /// `update` fills it in and runs again when the view updates.
    public func userActivity(_ activityType: String, isActive: Bool = true, _ update: @escaping (NSUserActivity) -> Void) -> some View {
        modifier(_UserActivityModifier(activityType: activityType, isActive: isActive, update: update))._needsHostEvent()
    }

    public func userActivity<P>(_ activityType: String, element: P?, _ update: @escaping (P, NSUserActivity) -> Void) -> some View {
        modifier(_UserActivityModifier(activityType: activityType, isActive: element != nil, element: element.map { $0 as Any }) { activity in
            if let element { update(element, activity) }
        })._needsHostEvent()
    }

    /// Handles a user activity of `activityType` continued from another device or Spotlight.
    public func onContinueUserActivity(_ activityType: String, perform action: @escaping (NSUserActivity) -> Void) -> some View {
        modifier(_ContinueActivityModifier(activityType: activityType, action: action))
            ._needsHostEvent(activityType == "dev.swift_host.share" ? "incomingShare" : #function)
    }
    public func buttonBorderShape(_ shape: ButtonBorderShape) -> some View { environment(\.buttonBorderShape, shape) }
    public func buttonSizing(_ sizing: ButtonSizing) -> some View { environment(\.buttonSizing, sizing) }
    /// Held buttons repeat their action (`.enabled`).
    public func buttonRepeatBehavior(_ behavior: ButtonRepeatBehavior) -> some View {
        environment(\.buttonRepeatBehavior, behavior)
    }
    public func textScale(_ scale: TextScale, isEnabled: Bool = true) -> some View {
        transformEnvironment(\._textTypography) { if isEnabled { $0.scale = scale } }
    }
    /// Radio-group pickers lay their options out in a row.
    public func horizontalRadioGroupLayout() -> some View { environment(\._horizontalRadioGroup, true) }
    public func flipsForRightToLeftLayoutDirection(_ enabled: Bool) -> some View {
        layoutDirectionBehavior(enabled ? .mirrors : .fixed)
    }
    public func symbolVariableValueMode(_ mode: SymbolVariableValueMode?) -> some View { environment(\.symbolVariableValueMode, mode) }
    public func symbolColorRenderingMode(_ mode: SymbolColorRenderingMode?) -> some View { environment(\.symbolColorRenderingMode, mode) }

    /// The style `.background` / `BackgroundStyle` resolves to inside this view.
    public func backgroundStyle<S: ShapeStyle>(_ style: S) -> some View {
        environment(\.backgroundStyle, AnyShapeStyle(style))
    }

    /// A trailing inspector column (macOS shows it beside the content).
    public func inspector<V: View>(isPresented: Binding<Bool>, @ViewBuilder content: () -> V) -> some View {
        modifier(_InspectorModifier(isPresented: isPresented, inspector: content()))
    }

    /// The inspector column's width (applied to the inspector's content).
    public func inspectorColumnWidth(_ width: CGFloat) -> some View {
        preference(key: InspectorWidthKey.self, value: width)
    }

    public func inspectorColumnWidth(min: CGFloat? = nil, ideal: CGFloat, max: CGFloat? = nil) -> some View {
        preference(key: InspectorWidthKey.self, value: ideal)
    }

    /// An async refresh action for the content (`\.refresh`).
    public func refreshable(action: @escaping @MainActor @Sendable () async -> Void) -> some View {
        environment(\.refresh, RefreshAction(action: action))._needsHostEvent()
    }

    /// Sizes the view relative to its container (approximated by filling the offered space).
    public func containerRelativeFrame(_ axes: Axis.Set, alignment: Alignment = .center) -> some View {
        frame(maxWidth: axes.contains(.horizontal) ? .infinity : nil, maxHeight: axes.contains(.vertical) ? .infinity : nil, alignment: alignment)
    }

    public func containerRelativeFrame(_ axes: Axis.Set, count: Int, span: Int = 1, spacing: CGFloat, alignment: Alignment = .center) -> some View {
        containerRelativeFrame(axes, alignment: alignment)
    }

    public func containerRelativeFrame(_ axes: Axis.Set, alignment: Alignment = .center, _ length: @escaping (CGFloat, Axis) -> CGFloat) -> some View {
        containerRelativeFrame(axes, alignment: alignment)
    }

    /// URLs opened in the app (Finder, `open`, custom schemes) while this view is in a window.
    public func onOpenURL(perform action: @escaping @MainActor (URL) -> Void) -> some View {
        modifier(_OpenURLHandlerModifier(action: action))._needsHostEvent()
    }
}

struct _SplitDividerLine: View {
    var body: some View { Rectangle().fill(Color.splitDivider).frame(width: 1) }
}

struct BackgroundStyleKey: EnvironmentKey { static let defaultValue: AnyShapeStyle? = nil }

extension EnvironmentValues {
    public var backgroundStyle: AnyShapeStyle? {
        get { self[BackgroundStyleKey.self] }
        set { self[BackgroundStyleKey.self] = newValue }
    }
}

/// Registers an `onOpenURL` handler while the view is on screen.
struct _OpenURLHandlerModifier: ViewModifier {
    let action: @MainActor (URL) -> Void
    @Environment(\.externalEventWindow) private var window
    @State private var token = _OpenURLToken()

    func body(content: Content) -> some View {
        token.action = action
        token.window = window
        let token = self.token
        return content
            .onAppear {
                token.appearances += 1
                if token.appearances == 1 { AppRuntime.urlHandlers.append(token) }
            }
            .onDisappear {
                // Replaced content appears before what it replaces is gone.
                token.appearances -= 1
                if token.appearances <= 0 { AppRuntime.urlHandlers.removeAll { $0 === token } }
            }
    }
}

@MainActor
final class _OpenURLToken {
    var appearances = 0
    var action: (@MainActor (URL) -> Void)?
    weak var window: ExternalEventWindow?
}

extension AppRuntime {
    /// Live `onOpenURL` handlers (the backend delivers opened URLs to them).
    static var urlHandlers: [_OpenURLToken] = []

    /// Delivers URLs opened in the app; returns false if no view handles them.
    @discardableResult
    public static func handleOpenURLs(_ urls: [URL]) -> Bool {
        var handled = false
        for url in urls {
            if let routed = routeExternalEvent(url.absoluteString, deliver: { graph in
                let handlers = urlHandlers.filter { $0.window?.graph === graph }
                for handler in handlers { handler.action?(url) }
                return !handlers.isEmpty
            }) {
                handled = handled || routed
            } else {
                let handlers = urlHandlers
                for handler in handlers { handler.action?(url) }
                handled = handled || !handlers.isEmpty
            }
        }
        return handled
    }

    /// Files and folders on the command line (`app <path>…`, or file URLs as a Linux .desktop file's `%U` passes them)
    /// go to the windows' `onOpenURL` handlers once they are up, as the Mac's open events do (the GTK and WinUI
    /// backends call this at launch). Options (`-name`, `--name`) and the argument after one are not paths.
    public static func openLaunchFiles(_ arguments: [String] = Array(CommandLine.arguments.dropFirst())) {
        let urls = arguments.indices.compactMap { index -> URL? in
            let argument = arguments[index]
            guard !argument.hasPrefix("-"), index == 0 || !arguments[index - 1].hasPrefix("-") else { return nil }
            if argument.hasPrefix("file://") { return URL(string: argument) }
            guard FileManager.default.fileExists(atPath: argument) else { return nil }
            return URL(fileURLWithPath: argument).standardizedFileURL
        }
        openWhenHandled(urls)
    }

    /// Delivers URLs that may come before a window is up (the one that started the app).
    public static func openWhenHandled(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        deliverWhenHandled(urls, attempts: 100)
    }

    /// Until a window's views are up and have registered their handlers (every 50 ms, up to `attempts` times).
    private static func deliverWhenHandled(_ urls: [URL], attempts: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + (attempts == 100 ? 0 : 0.05)) {
            MainActor.assumeIsolated {
                if handleOpenURLs(urls) { return }
                if attempts > 1 { deliverWhenHandled(urls, attempts: attempts - 1) } else { print("[SwiftUI] No view opens links: \(urls.count) dropped") }
            }
        }
    }
}

struct HorizontalRadioGroupKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    var _horizontalRadioGroup: Bool {
        get { self[HorizontalRadioGroupKey.self] }
        set { self[HorizontalRadioGroupKey.self] = newValue }
    }
}

struct ButtonRepeatsKey: EnvironmentKey { static let defaultValue = ButtonRepeatBehavior.automatic }
struct ToggleButtonIsOnKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    public var buttonRepeatBehavior: ButtonRepeatBehavior {
        get { self[ButtonRepeatsKey.self] }
        set { self[ButtonRepeatsKey.self] = newValue }
    }
    /// The button is a `.button`-style toggle that is on (drawn selected).
    var _toggleButtonIsOn: Bool {
        get { self[ToggleButtonIsOnKey.self] }
        set { self[ToggleButtonIsOnKey.self] = newValue }
    }
}

struct InspectorWidthKey: PreferenceKey {
    static let defaultValue: CGFloat? = nil
    static func reduce(value: inout CGFloat?, nextValue: () -> CGFloat?) { value = nextValue() ?? value }
}

/// The inspector column: 270pt unless its content sets `inspectorColumnWidth`.
struct _InspectorModifier<Inspector: View>: ViewModifier {
    let isPresented: Binding<Bool>
    let inspector: Inspector
    @State private var width: CGFloat?

    func body(content: Content) -> some View {
        HStack(spacing: 0) {
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
            if isPresented.wrappedValue {
                _SplitDividerLine()
                inspector
                    .onPreferenceChange(InspectorWidthKey.self) { width = $0 }
                    .frame(width: width ?? 270)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .transition(.move(edge: .trailing))
            }
        }
    }
}

/// Refreshes content (`refreshable`); call it as a function: `await refresh?()`.
public struct RefreshAction: Sendable {
    let action: @MainActor @Sendable () async -> Void
    public func callAsFunction() async { await action() }
}

struct RefreshActionKey: EnvironmentKey { static let defaultValue: RefreshAction? = nil }

extension EnvironmentValues {
    public var refresh: RefreshAction? {
        get { self[RefreshActionKey.self] }
        set { self[RefreshActionKey.self] = newValue }
    }
}

// MARK: - User activities (Handoff)

@MainActor
final class _UserActivityBox {
    var activity: NSUserActivity?
}

private struct _UserActivityState: Equatable {
    let type: String
    let isActive: Bool
    let element: Any?

    static func == (lhs: Self, rhs: Self) -> Bool {
        guard lhs.type == rhs.type, lhs.isActive == rhs.isActive else { return false }
        switch (lhs.element, rhs.element) {
        case (nil, nil): return true
        case let (first?, second?): return GraphComparison.compareAny(first, second)
        default: return false
        }
    }
}

struct _UserActivityModifier: ViewModifier {
    let activityType: String
    let isActive: Bool
    var element: Any? = nil
    let update: (NSUserActivity) -> Void
    @State private var box = _UserActivityBox()

    func body(content: Content) -> some View {
        let box = self.box
        return content
            .onAppear { refresh(box) }
            .onChange(of: _UserActivityState(type: activityType, isActive: isActive, element: element)) { refresh(box) }
            .onDisappear {
                box.activity?.invalidate()
                box.activity = nil
            }
    }

    private func refresh(_ box: _UserActivityBox) {
        guard isActive else {
            box.activity?.resignCurrent()
            return
        }
        if box.activity?.activityType != activityType {
            box.activity?.invalidate()
            box.activity = NSUserActivity(activityType: activityType)
        }
        guard let activity = box.activity else { return }
        update(activity)
        activity.needsSave = true
        activity.becomeCurrent()
    }
}

@MainActor
final class _ActivityHandler {
    var activityType: String
    var action: (NSUserActivity) -> Void
    weak var window: ExternalEventWindow?
    init(activityType: String, action: @escaping (NSUserActivity) -> Void) {
        self.activityType = activityType
        self.action = action
    }
}

struct _ContinueActivityModifier: ViewModifier {
    let activityType: String
    let action: (NSUserActivity) -> Void
    @Environment(\.externalEventWindow) private var window
    @State private var handler: _ActivityHandler?

    func body(content: Content) -> some View {
        handler?.activityType = activityType
        handler?.action = action
        return content
            .onAppear {
                let handler = _ActivityHandler(activityType: activityType, action: action)
                handler.window = window
                self.handler = handler
                AppRuntime.activityHandlers.append(handler)
            }
            .onDisappear {
                AppRuntime.activityHandlers.removeAll { $0 === handler }
            }
    }
}

extension AppRuntime {
    /// Live `onContinueUserActivity` handlers.
    static var activityHandlers: [_ActivityHandler] = []

    /// Delivers a continued user activity; returns false if no view handles its type.
    /// Whether a view handles continued activities of this type.
    public static func handlesUserActivity(type: String) -> Bool {
        if activityHandlers.contains(where: { $0.activityType == type }) { return true }
        // An unopened scene can only match after the host supplies the activity's identifier.
        return (openExternalEventScene != nil || presentWindow != nil)
            && externalEventScenes.contains { $0.externalEventConditions?.isEmpty == false }
    }

    @discardableResult
    public static func continueUserActivity(_ activity: NSUserActivity) -> Bool {
        let identifier = activity.targetContentIdentifier ?? activity.webpageURL?.absoluteString
        if let routed = routeExternalEvent(identifier, deliver: { graph in
            let handlers = activityHandlers.filter { $0.activityType == activity.activityType && $0.window?.graph === graph }
            for handler in handlers { handler.action(activity) }
            return !handlers.isEmpty
        }) { return routed }
        let matching = activityHandlers.filter { $0.activityType == activity.activityType }
        for handler in matching { handler.action(activity) }
        return !matching.isEmpty
    }
}
