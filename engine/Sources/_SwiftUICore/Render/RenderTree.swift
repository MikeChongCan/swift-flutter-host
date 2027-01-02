import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Platform-independent description of what a platform node shows. Backends switch over it.
///
/// Its layout is fixed: payloads holding Foundation's resilient types (`URL` in text, `Date` in date
/// pickers) are boxed (`indirect`). Otherwise the size of every type storing a `RenderContent` is known
/// only at run time, and the field offsets of classes like `RenderNode` and `NodeAnimation` come from
/// globals the runtime fills in when the class is first used; in the AppKit catalog the first
/// `NodeAnimation` was stored through one of them still zero, which overwrote its class pointer, and
/// releasing it crashed in `Renderer.tick`.
/// The big payloads are boxed: every node of the tree holds two contents, and most hold nothing.
public enum RenderContent: Equatable {
    case empty
    indirect case text(ResolvedText)
    case color(Color.Resolved)
    indirect case shape(ResolvedShape)
    indirect case image(ResolvedImage)
    /// Container: children are the label.
    indirect case button(ResolvedButton)
    case toggle(ResolvedToggle)
    indirect case textField(ResolvedTextField)
    indirect case slider(ResolvedSlider)
    /// Container: children are the scrollable content.
    indirect case scrollView(ResolvedScrollView)
    /// Container applying a display effect to its children.
    indirect case effect(DisplayEffect)
    indirect case datePicker(ResolvedDatePicker)
    case colorWell(Color.Resolved)
    /// Canvas drawing commands, in the node's local coordinates.
    case drawing([DrawCommand])
    /// An embedded native view (representables).
    case platformView(PlatformViewToken)
}

public struct ResolvedDatePicker: Equatable, Sendable {
    public var date: Date
    public var components: DatePickerComponents
    public var isEnabled: Bool
    public var style: DatePickerStyleKind = .automatic
    public var range: ClosedRange<Date>?
}

/// Date picker presentations (`datePickerStyle`).
public enum DatePickerStyleKind: Hashable, Sendable { case automatic, compact, field, stepperField, graphical }

public struct ResolvedShape: Equatable, Sendable {
    public var path: Path
    public var fill: Color.Resolved?
    public var stroke: Color.Resolved?
    public var lineWidth: CGFloat
    /// Gradient paint replacing `fill` / `stroke` color when set.
    public var gradient: ResolvedGradient?
    /// Paints beyond the color and gradient cases used by all renderers.
    public var customPaint: ResolvedPaint?
    public var strokeStyle: StrokeStyle?
    public var shadow: ResolvedShadow?
    /// Size the path was built for; backends scale it to the node's current (possibly animating)
    /// frame. Zero means "draw as is".
    public var pathSize: CGSize = .zero
}

public struct ResolvedButton: Equatable, Sendable {
    public var style: ButtonStyleKind
    public var isEnabled: Bool
    public var tint: Color.Resolved?
    /// The action repeats while the button is held (`buttonRepeatBehavior(.enabled)`).
    public var repeats = false
    public var borderShape = ButtonBorderShape.automatic
    /// A `.button`-style toggle that is on: drawn with the selected (darker) bezel.
    public var isOn = false
    public var colorScheme: ColorScheme = .light
    /// Changes to the shortcut also invalidate a phone button's keyboard interest.
    public var hasShortcut = false
    /// The button paints its list row's press feedback.
    public var isListRow = false
}

public struct ResolvedToggle: Equatable, Sendable {
    public var isOn: Bool
    public var style: ToggleStyleKind
    public var isEnabled: Bool
    /// A checkbox showing the mixed state (`Toggle(sources:isOn:)`).
    public var isMixed = false
    public var controlSize: ControlSize = .regular
}

private enum UIKitTextInputKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// A represented control already posts its own UIKit editing notifications.
    @_spi(UIKit) public var _hasUIKitTextInput: Bool {
        get { self[UIKitTextInputKey.self] }
        set { self[UIKitTextInputKey.self] = newValue }
    }
}

public struct ResolvedTextField: Equatable, Sendable {
    @_spi(UIKit) public var hasUIKitTextInput = false
    public var submitLabel: SubmitLabel?
    public var keyboardScheme: ColorScheme?
    public var text: String
    public var placeholder: String
    public var isEnabled: Bool
    public var font: Font.Resolved
    public var isSecure = false
    public var isMultiline = false
    public var style: TextFieldStyleKind = .automatic
    public var borderShape: TextInputBorderShape?
    /// Requested focus state from `@FocusState` (backends make the field first responder).
    public var wantsFocus = false
    public var color: Color.Resolved = Color.Resolved(red: 0, green: 0, blue: 0)
    /// Vertical-axis text field: a bezeled field whose text wraps.
    public var wraps = false
    public var strikethroughStyle: ResolvedText.LineStyle? = nil
    /// Text editors: the find bar is available (`findDisabled`) / shown (`findNavigator`).
    public var isFindEnabled = true
    public var showsFindNavigator = false
    /// `autocorrectionDisabled`.
    public var isAutocorrectionDisabled = false
    /// `textContentType` (an autofill content type identifier).
    public var contentType: String?
    /// `writingToolsBehavior` (text editors).
    public var writingTools = WritingToolsBehavior.automatic
    /// Text editors offer the rich-text formatting bar (`textInputFormattingControlVisibility`).
    public var showsFormattingControls = false
    /// Text alignment (`multilineTextAlignment`).
    public var alignment: TextAlignment = .leading
    public var layoutDirection: LayoutDirection = .leftToRight
    public var writingDirection: LayoutDirection? = nil
    public var alignmentDirection: LayoutDirection? = nil
    public var typesettingLocale: String? = nil
    public var selectionAffinity: TextSelectionAffinity = .automatic
    public var hasMixedParagraphDirections = false
    /// Soft keyboard (`keyboardType`; UIKeyboardType raw value, 0 = default).
    public var keyboardType = 0
    /// `textInputAutocapitalization`: nil default, 0 never, 1 words, 2 sentences, 3 characters.
    public var autocapitalization: Int?
    /// A `TextEditor(text:selection:)`: the backend reports selection changes (`setSelection`).
    public var tracksSelection = false
    /// The selection the binding holds, in UTF-16 offsets (nil: none set).
    public var selection: Range<Int>?
    /// Text editors: a gutter numbers the lines (`textEditorLineNumbers`).
    public var showsLineNumbers = false
    /// Text editors: `lineSpacing`
    public var lineSpacing: CGFloat = 0
    /// `TextEditor(text: Binding<AttributedString>)`: the text's foreground colors, by Unicode scalar offsets.
    public var foregroundRuns: [ForegroundRun] = []
    /// `textEditorHighlighting`: weights, slants, sizes and grounds besides the colors, by UTF-16 offsets.
    public var styleRuns: [StyleRun] = []

    public struct StyleRun: Equatable, Sendable {
        /// UTF-16 offsets
        public var range: Range<Int>
        public var background: Color.Resolved?
        public var isBold: Bool, isItalic: Bool, isStruckThrough: Bool, isMonospaced: Bool
        public var scale: CGFloat
        /// A live preview, with the run's color
        public var preview: TextEditorPreview?
        public var color: Color.Resolved?
        public var shows: TextEditorRun.Phase
        /// Where the caret turns the preview into the source
        public var block: Range<Int>?
        public var font: Font.Resolved? = nil
        public var isUnderlined = false
        public var tracking: CGFloat? = nil
    }

    /// A range of the text drawn in one color.
    public struct ForegroundRun: Equatable, Sendable {
        public var range: Range<Int>
        public var color: Color.Resolved
        public init(range: Range<Int>, color: Color.Resolved) {
            self.range = range
            self.color = color
        }
    }
}

public struct ResolvedSlider: Equatable, Sendable {
    public var controlSize: ControlSize = .regular
    /// `sliderThumbVisibility(.hidden)`: the track only.
    public var showsThumb = true
    public var value: Double
    public var range: ClosedRange<Double>
    public var isEnabled: Bool
}

public struct ResolvedScrollView: Equatable, Sendable {
    public var axes: Axis.Set
    public var contentSize: CGSize
    public var contentOrigin: CGPoint
    public var showsIndicators: Bool
    /// Programmatic scroll request (ScrollViewReader); applied when `scrollRequestID` changes.
    public var requestedOffset: CGPoint? = nil
    public var scrollRequestID: Int = 0
    public var isScrollEnabled = true
    public var verticalIndicator = ScrollIndicatorVisibility.automatic
    public var horizontalIndicator = ScrollIndicatorVisibility.automatic
    public var verticalBounce = ScrollBounceBehavior.automatic
    public var horizontalBounce = ScrollBounceBehavior.automatic
    public var clipsContent = true
    /// Where the content starts (`defaultScrollAnchor`), applied once the content has a size.
    public var initialAnchor: UnitPoint?
    /// Incremented to flash the scroll indicators.
    public var flashCount = 0
    /// Whether it rests only where `scrollTargetBehavior` says (`RenderActions.scrollSnapTarget`)
    public var snaps = false
    public var canRefresh = false
    public var isRefreshing = false
    public var refreshTitleHeight: CGFloat = 0
    public var animatesScrollRequest = false
    /// Layout moved the viewport to keep the same row under the pointer.
    public var correctsScrollLayout = false
    /// Whether dragging the content puts the on-screen keyboard away (`scrollDismissesKeyboard`)
    public var dismissesKeyboard = false
    public var indicatorInsets = EdgeInsets()
    public var edgeEffects: ResolvedScrollEdgeEffects?
}

public enum DisplayEffect: Equatable, Sendable {
    case opacity(Double)
    case clip(Path)
    case tapTarget
    /// Scale and rotation about `anchor` (unit point of the view), then the offset.
    case transform(offset: CGSize, scale: CGSize, rotationDegrees: Double, anchor: UnitPoint)
    /// A projective transform in the view's coordinates (`GeometryEffect`, 3D rotation).
    case projection(ProjectionTransform)
    case shadow(ResolvedShadow)
    case blur(radius: CGFloat, opaque: Bool)
    case compositingGroup
    /// The container is masked by its last child, a `.maskSource` node (`.mask { ... }`).
    case mask
    /// The mask content: drawn only as the alpha mask of its `.mask` parent.
    case maskSource
    /// A plain container (e.g. an accessibility element grouping its children).
    case group
    /// A view that can take keyboard focus (`focusable`).
    case focusable(wantsFocus: Bool, showsFocusRing: Bool)
    /// Mouse pointer over the view (`pointerStyle`, `pointerVisibility`).
    case pointer(PointerStyle?, hidden: Bool)
    /// A color filter on the view's rendering (`grayscale`, `saturation`, `colorInvert`, ...).
    case colorFilter(ColorFilter)
    /// How the view composites with what is behind it.
    case blendMode(BlendMode)
    /// A fragment program applied to the rasterized contents.
    case shaderEffect([ResolvedShaderEffect])
    case backgroundExtension(EdgeInsets)
    case glassSurface(ResolvedGlassEffect)
    /// The hit-testing area of the content (`contentShape`), in the view's coordinates.
    case contentShape(Path)
    /// System gesture exclusion at the edges, in physical order (leading is left).
    case systemGestureExclusion(Edge.Set)
}

public struct ResolvedShadow: Equatable, Sendable {
    public var color: Color.Resolved
    public var radius: CGFloat
    public var offset: CGSize
    public var isInner = false
    public var drawingOptions: GraphicsContext.ShadowOptions = []
    public var drawingBlendMode: BlendMode = .normal

    static func interpolate(_ a: ResolvedShadow, _ b: ResolvedShadow, _ t: Double) -> ResolvedShadow {
        ResolvedShadow(color: .interpolate(a.color, b.color, t), radius: lerp(a.radius, b.radius, t),
                       offset: CGSize(width: lerp(a.offset.width, b.offset.width, t), height: lerp(a.offset.height, b.offset.height, t)),
                       isInner: b.isInner, drawingOptions: b.drawingOptions, drawingBlendMode: b.drawingBlendMode)
    }
}

/// The text and the selection (UTF-16 offsets; nil: the field has no selection binding, or it holds none) of a text field.
public struct TextFieldValue: Hashable, Sendable {
    public var text: String
    public var selection: Range<Int>?
    public init(text: String, selection: Range<Int>? = nil) {
        self.text = text
        self.selection = selection
    }

    /// By code units: "é" as one or as two characters is the same `String`, but the offsets of a selection or an edit differ.
    public static func == (a: TextFieldValue, b: TextFieldValue) -> Bool { a.selection == b.selection && a.text.utf8.elementsEqual(b.text.utf8) }
    public func hash(into hasher: inout Hasher) {
        hasher.combine(selection)
        for unit in text.utf8 { hasher.combine(unit) }
    }
}

/// Event handlers attached to a platform node. Handlers read the latest view value when they fire.
public struct RenderActions {
    @_spi(FlutterBackend) public var pencilDoubleTap: (@MainActor (PencilDoubleTapGestureValue) -> Void)?
    @_spi(FlutterBackend) public var pencilSqueeze: (@MainActor (PencilSqueezeGesturePhase) -> Void)?
    @_spi(FlutterBackend) public var interactionActivityTag: (@MainActor () -> String?)?
    public var primary: (@MainActor () -> Void)?
    /// Opens a link clicked in text (Markdown links), through the environment's `openURL`.
    public var openURL: (@MainActor (URL) -> Void)?
    public var setBool: (@MainActor (Bool) -> Void)?
    public var setText: (@MainActor (String) -> Void)?
    /// Like `setText`, for a host that shows text and selection as one value. Returns whether the binding's setter changed the selection
    /// itself. Its offsets do not tell: the same indices can have other offsets in the new text.
    public var editText: (@MainActor (String) -> Bool)?
    /// The text view's selection changed (UTF-16 offsets).
    public var setSelection: (@MainActor (Range<Int>) -> Void)?
    /// What the field's bindings hold now, without updating the graph: a state change is seen before the next update.
    public var currentText: (@MainActor () -> TextFieldValue?)?
    public var setDouble: (@MainActor (Double) -> Void)?
    /// A continuous control's interaction began (true) or ended (false).
    public var editingChanged: (@MainActor (Bool) -> Void)?
    public var setDate: (@MainActor (Date) -> Void)?
    public var setColor: (@MainActor (Color.Resolved) -> Void)?
    /// Press state for tap targets (custom ButtonStyles).
    public var pressed: (@MainActor (Bool) -> Void)?
    /// Return key in text fields.
    public var submit: (@MainActor () -> Void)?
    public var focusChanged: (@MainActor (Bool) -> Void)?
    public var hover: (@MainActor (Bool) -> Void)?
    /// The pointer location while it is over the view (local coordinates), nil when it leaves.
    public var hoverLocation: (@MainActor (CGPoint?) -> Void)?
    /// Raw pointer events in the node's local coordinates (gestures).
    public var pointer: (@MainActor (PointerEvent) -> Void)?
    public var touch: (@MainActor () -> TouchRequirements)?
    /// A phone slider's pointer action needs horizontal drag arbitration.
    public var isSliderDrag = false
    /// A phone list row's horizontal swipe or held vertical drag.
    public var listGesture: ListGestureAction?
    /// A phone sheet receives a vertical drag after the host arbitrates its scroll views.
    public var sheetDrag: SheetDragAction?
    /// The button's `.keyboardShortcut` now; nil without one or while the button is disabled.
    public var keyboardShortcut: (@MainActor () -> KeyboardShortcut?)?
    /// Right click / long press (context menus).
    /// At the click or the long press in the view, where the backend knows it.
    public var secondaryClick: (@MainActor (CGPoint?) -> Void)?
    /// Scroll views report their content offset.
    public var scrolled: (@MainActor (CGPoint) -> Void)?
    /// Scroll views: the number of the newest scroll request, also of one that the backend has not been given yet. An offset from before it is old.
    public var newestScrollRequest: (@MainActor () -> Int)?
    /// Responder-chain actions handled by the view (selector name → handler; false = not handled).
    public var commands: [String: @MainActor () -> Bool] = [:]
    /// Scroll views: the user's scroll phase changed (backends report tracking/interacting/idle).
    public var scrollPhase: (@MainActor (ScrollPhase) -> Void)?
    /// Scroll views: where a user scroll that ended at the given offset should settle (paging,
    /// view-aligned targets); nil keeps the offset.
    public var scrollSnapTarget: (@MainActor (CGPoint) -> CGPoint?)?
    /// A pull or a spoken refresh action starts one task per scroll view.
    public var refresh: (@MainActor () -> Void)?
    /// Settle a projected end position with the host's current gesture velocity.
    public var settleScroll: (@MainActor (CGPoint, CGVector) -> Void)?
    /// Drop destination: accepted type identifiers (UTType identifiers on Apple platforms).
    public var dropTypes: [String] = []
    /// Drag enters (`true`) / leaves (`false`) the node.
    public var dropTargeted: (@MainActor (Bool) -> Void)?
    /// Drag moved over the node (local coordinates).
    public var dropUpdated: (@MainActor (CGPoint) -> Void)?
    /// Items dropped (platform item providers, e.g. `NSItemProvider`) at a local location.
    /// Returns whether the drop was accepted.
    public var drop: (@MainActor (_ providers: [AnyObject], _ location: CGPoint) -> Bool)?
    var acceptsDrop: (@MainActor (DragInteraction) -> Bool)?
    var dropConfiguration: (@MainActor (DropSession) -> DropConfiguration?)?
    var dropValidation: (@MainActor (CGPoint) -> Bool)?
    var dropProposal: (@MainActor (CGPoint) -> DropOperation?)?
    var dropObserver: (@MainActor (DropSession) -> Void)?
    var dragItems: (@MainActor () -> _DragPayload?)?
    @_spi(FlutterBackend) public var isDragPreview = false
    /// Drag source: makes the item provider (`NSItemProvider` on Apple platforms) for a drag.
    public var dragItem: (@MainActor () -> AnyObject?)?
    @_spi(FlutterBackend) public var canSpringLoad: (@MainActor () -> Bool)?
    /// Tooltip (`.help`).
    public var toolTip: String?
    /// Key presses (`onKeyPress`, `onExitCommand`, ...).
    public var keyPress: (@MainActor (KeyPress) -> KeyPress.Result)?
    /// Edit > Paste (`onPasteCommand`): accepted type identifiers and the handler.
    public var pasteTypes: [String] = []
    public var paste: (@MainActor ([AnyObject]) -> Void)?
    /// The backend's raw input over the view (`_onPlatformInput`; GTK: `GtkInputEvent`): every button, the wheel, and
    /// keys while it has focus. Returns whether the view took it.
    public var platformInput: (@MainActor (Any) -> Bool)?
    /// Keys that a view of the engine takes for an extra of some platforms (typing selects a row of a list). Nothing is missing without them.
    public var isKeyPressOptional = false
    public init() {}
}

public struct PointerEvent: Sendable {
    public enum Phase: Sendable { case began, moved, ended, cancelled }
    /// Flutter delivers hold deadlines from its own event loop.
    public var hostTimed = false
    public var inputKind: GestureInputKinds = .directTouch
    public var contactID: Int64?
    public var modifierKeys: EventModifiers = []
    public var inputDevicePose: SpatialEventCollection.Event.InputDevicePose?
    public var holdDeadline = false
    public var holdDuration: Double?
    var gestureSize: CGSize?
    var originInSpace: (@MainActor (CoordinateSpace) -> CGPoint)?
    var deferTap = false
    var spokenAction: TouchRequirements.Action?
    public var tapTimeout = false
    public var phase: Phase
    public var location: CGPoint
    public var timestamp: Double
    /// Two fingers on the view: how far they have spread and turned since the second came down. Nil with one finger,
    /// and always with a mouse.
    public var pinch: Pinch?

    public struct Pinch: Hashable, Sendable {
        public var magnification: CGFloat
        public var degrees: Double
        /// Between the two fingers when the second came down.
        public var startLocation: CGPoint
        public init(magnification: CGFloat, degrees: Double, startLocation: CGPoint) {
            self.magnification = magnification
            self.degrees = degrees
            self.startLocation = startLocation
        }
    }

    public init(phase: Phase, location: CGPoint, timestamp: Double, pinch: Pinch? = nil) {
        self.phase = phase
        self.location = location
        self.timestamp = timestamp
        self.pinch = pinch
    }
}

// RenderNode and Renderer live in Renderer.swift.

/// Measurement services a backend provides to layout.
@MainActor
public protocol PlatformServices: AnyObject {
    func measureText(_ text: ResolvedText, proposal: ProposedViewSize) -> CGSize
    func textLayout(_ text: ResolvedText, size: CGSize) -> TextLayoutMeasurement?
    /// Distance from the top of the text to its first baseline.
    func firstBaseline(of text: ResolvedText) -> CGFloat
    /// Inline images can change the metrics of individual lines as the text wraps.
    func textBaselines(_ text: ResolvedText, width: CGFloat) -> (first: CGFloat, last: CGFloat)?
    /// The default font can have the leading of a text style even when the app supplies no font.
    var defaultTextFont: Font { get }
    /// Whether a display scale change invalidates measured text and its alignment guides.
    var measuresTextInPixels: Bool { get }
    /// Unrounded first line and distance between baselines, for backends that measure these separately.
    func textLineMetrics(_ text: ResolvedText) -> (height: CGFloat, pitch: CGFloat)?
    func imageSize(_ image: ResolvedImage) -> CGSize
    /// Intrinsic distance from the top to the baseline. Nil uses the bottom edge.
    func imageBaseline(_ image: ResolvedImage) -> CGFloat?
    func controlMetrics(_ control: ControlKind) -> ControlMetrics
    /// Font-dependent vertical spacing of text (nil: plain default spacing).
    func textSpacing(_ font: Font.Resolved) -> TextSpacing?
    /// Exact (not pixel-rounded) width of a single line of text, e.g. a text field's prompt.
    func unroundedTextWidth(_ text: ResolvedText) -> CGFloat
    /// What a button of the automatic style is on this platform. iOS: `.borderless`, tinted text without a bezel. Read once per view graph.
    var automaticButtonStyle: ButtonStyleKind { get }
    /// Whether every text and symbol that is disabled fades to half, as on macOS. iOS leaves that to the button style: a borderless label
    /// without a colour of its own turns grey, a plain one fades, anything else keeps its colour. Read once per view graph.
    var dimsDisabledContent: Bool { get }
    /// Whether a divider takes one display pixel instead of one point in layout.
    var usesHairlineDividers: Bool { get }
    /// The colours of text and symbols. Read once per view graph.
    var labelColors: LabelColors { get }
    /// Whether rounded shapes have Apple's corners: the continuous curve unless an app asks for `.circular`. If not, all corners are arcs.
    /// Read once per view graph, for all paths of the process.
    var drawsAppleCorners: Bool { get }
}

extension PlatformServices {
    public func textLayout(_ text: ResolvedText, size: CGSize) -> TextLayoutMeasurement? { nil }
    public func textBaselines(_ text: ResolvedText, width: CGFloat) -> (first: CGFloat, last: CGFloat)? { nil }
    public func imageBaseline(_ image: ResolvedImage) -> CGFloat? { nil }
    public var defaultTextFont: Font { .defaultFont }
    public var measuresTextInPixels: Bool { false }
    public func textLineMetrics(_ text: ResolvedText) -> (height: CGFloat, pitch: CGFloat)? { nil }
    public func textSpacing(_ font: Font.Resolved) -> TextSpacing? { nil }
    public func unroundedTextWidth(_ text: ResolvedText) -> CGFloat { measureText(text, proposal: .unspecified).width }
    public var automaticButtonStyle: ButtonStyleKind { .automatic }
    public var dimsDisabledContent: Bool { true }
    public var usesHairlineDividers: Bool { false }
    public var labelColors: LabelColors { .macOS }
    public var drawsAppleCorners: Bool { false }
}

public enum ControlKind: Hashable, Sendable {
    case button(ButtonStyleKind)
    case checkbox
    case `switch`
    /// Text fields: `contentInsets` surround one text line (or a `fixedHeight`).
    case textField(TextFieldStyleKind)
    case slider
    /// A field-style date picker showing the date and/or the time.
    case datePicker(date: Bool, time: Bool, style: DatePickerStyleKind)
}

/// The control design SwiftUI uses: apps targeting macOS 26 or later get the taller, rounder
/// controls; earlier deployment targets keep the classic ones (as Apple's SwiftUI decides).
public enum ControlDesign: Hashable, Sendable { case classic, modern }

public struct ControlMetrics: Hashable, Sendable {
    /// The design these metrics are for (control sizes scale differently).
    public var design: ControlDesign = .classic
    /// Insets around a container control's label.
    public var contentInsets: EdgeInsets
    /// Fixed or minimum size of the control chrome.
    public var minSize: CGSize
    /// Ideal width for controls without intrinsic width (text fields, sliders).
    public var idealWidth: CGFloat
    /// Height independent of the content's font (e.g. rounded-border text fields).
    public var fixedHeight: CGFloat?
    /// The backend's own control-size table (height, horizontal inset); nil uses SwiftUI's
    /// macOS sizes for the design.
    public var sizeTable: [ControlSize: SizeVariant]?
    /// Switches: the size of the compact (mini) switch grouped forms use; nil uses SwiftUI's
    /// macOS size (26 × 16). Backends whose native switch can't shrink set their own.
    public var compactSize: CGSize?
    /// Check boxes: the size of a radio group's buttons; nil uses SwiftUI's macOS size (14 × 14).
    public var radioSize: CGSize?

    public struct SizeVariant: Hashable, Sendable {
        public var height: CGFloat
        public var horizontalInset: CGFloat
        public init(height: CGFloat, horizontalInset: CGFloat) {
            self.height = height
            self.horizontalInset = horizontalInset
        }
    }

    public init(contentInsets: EdgeInsets = EdgeInsets(), minSize: CGSize = .zero, idealWidth: CGFloat = 0, fixedHeight: CGFloat? = nil) {
        self.contentInsets = contentInsets
        self.minSize = minSize
        self.idealWidth = idealWidth
        self.fixedHeight = fixedHeight
    }
}

/// A rendering backend: creates/updates platform views for render nodes.
@MainActor
public protocol RenderBackend: PlatformServices {
    var supportsCompositing: Bool { get }
    var supportsLocalTransfer: Bool { get }
    var supportsTextSelection: Bool { get }
    var supportsSystemGestureExclusion: Bool { get }
    var interfaceFamily: InterfaceFamily { get }
    /// The view that hosts the root of the tree.
    var rootHandle: AnyObject { get }
    /// Creates a view for a platform node, configured with its current content, frame and actions.
    func makeView(for node: RenderNode) -> AnyObject
    func updateContent(of view: AnyObject, node: RenderNode)
    func setFrame(of view: AnyObject, node: RenderNode)
    /// Replaces the platform children of a container view (z-order: first is bottom-most).
    func setChildren(of view: AnyObject, node: RenderNode, to children: [AnyObject])
    /// Replaces the children in `range` of the list last given to the container with `children`
    /// (`all` is the whole new list). The renderer sends only the range that changed, so building
    /// one view in a container of thousands touches that view; the default sets the whole list.
    func replaceChildren(of view: AnyObject, node: RenderNode, range: Range<Int>, with children: [AnyObject], all: [AnyObject])
    /// Applies `node.presentation` (transition opacity / transform), relative to the view's frame.
    func setPresentation(of view: AnyObject, node: RenderNode)
    /// Opens a URL with the platform's default handler (`Link`, `openURL`).
    func openURL(_ url: URL)
    /// The same; `completion` hears whether it was opened. A backend that cannot know says true. Not at once where the platform needs time.
    func openURL(_ url: URL, completion: @escaping @MainActor (Bool) -> Void)
    /// Shows a file in its folder in the system's file manager (`SystemFiles.reveal`).
    func revealFile(_ url: URL)
    /// Shows a native open/save panel; `completion` gets the chosen URLs, or nil when cancelled.
    func presentFileDialog(_ request: FileDialogRequest, completion: @escaping @MainActor ([URL]?) -> Void)
    /// A provider can still be copying the selection when the system panel closes.
    func presentFileDialog(_ request: FileDialogRequest, onDismiss: @escaping @MainActor () -> Void, completion: @escaping @MainActor ([URL]?) -> Void)
    /// Shows a file in the system's viewer or in the app that the user has for it (`quickLookPreview`). `completion`: whether it was opened.
    func previewFile(_ file: URL, completion: @escaping @MainActor (Bool) -> Void)
    #if canImport(UniformTypeIdentifiers)
    /// Lets the user pick one photo or video (`PhotosPicker`); `completion` gets nil when cancelled.
    func presentMediaPicker(_ request: MediaPickerRequest, completion: @escaping @MainActor (PickedMedia?) -> Void)
    /// Lets the user pick photos or videos; `completion` gets nil when cancelled.
    func presentMediaBatch(_ request: MediaPickerRequest, completion: @escaping @MainActor ([PickedMedia]?) -> Void)
    #endif
    /// Shows the platform share sheet (`ShareLink`) for URLs, strings or other platform items.
    func share(_ items: [Any])
    func systemActivity(_ name: String, options: [String: [String]], completion: @escaping @MainActor ([String]?) -> Void) -> Bool
    /// Writes items (strings, URLs, attributed strings, item providers, images) to the pasteboard.
    func writeToPasteboard(_ items: [Any])
    /// Plays haptic feedback.
    func performHapticFeedback(_ feedback: SensoryFeedback)
    /// The pasteboard's items as item providers.
    func readPasteboard() -> [NSItemProvider]
    /// The pasteboard's text, read now (nil when it holds none).
    func readPasteboardString() -> String?
    /// Decodes image data (PNG, JPEG, ...) into a platform image.
    func decodeImage(_ data: Data, scale: CGFloat) -> PlatformImage?
    /// Whether the backend draws cap insets and tiles for bitmap images.
    var supportsImageResizing: Bool { get }
    var supportsShapeDrawingOptions: Bool { get }
    var supportsSymbolPaint: Bool { get }
    /// Whether text shaping accepts per-paragraph direction, locale, and nominal metrics.
    var supportsTextTypography: Bool { get }
    var supportsTextInputBorderShape: Bool { get }
    /// The same cut to `maxPixelSize` on its long side, without holding up the main thread where the backend can.
    func decodeImage(_ data: Data, maxPixelSize: Int?) async -> PlatformImage?
    /// Called before the renderer applies a batch of changes (a commit or an animation frame); every
    /// call until `didCommit()` belongs to it (AppKit opens one Core Animation transaction for it).
    func willCommit()
    /// Called after the renderer applied a batch of changes (e.g. to refresh view masks).
    func didCommit()
    /// Applies `node.accessibility` to the node's view.
    func updateAccessibility(of view: AnyObject, node: RenderNode)
    /// The app uses an API that the engine does not carry out (`_UnsupportedModifier`). For what is no view see `UnsupportedNotes`.
    func reportUnsupported(_ name: String, path: ViewPath)
    /// The app uses an API that works only if the host sends it an event of the system, and that no render node shows (`onOpenURL`, ...).
    func usesHostEvent(_ name: String, path: ViewPath)
}

extension RenderBackend {
    public var supportsCompositing: Bool { false }
    public var supportsTextSelection: Bool { false }
    public var supportsLocalTransfer: Bool { false }
    public var supportsSystemGestureExclusion: Bool { false }
    public var interfaceFamily: InterfaceFamily { .desktop }
    public func replaceChildren(of view: AnyObject, node: RenderNode, range: Range<Int>, with children: [AnyObject], all: [AnyObject]) {
        setChildren(of: view, node: node, to: all)
    }
    public func setPresentation(of view: AnyObject, node: RenderNode) {}
    public func openURL(_ url: URL) {}
    public func openURL(_ url: URL, completion: @escaping @MainActor (Bool) -> Void) {
        // The app's own page in the system's settings (UIApplication.openSettingsURLString): a backend that knows it has its own version of this.
        if url.scheme == "app-settings" {
            UnsupportedNotes.shared.add("UIApplication.openSettingsURLString")
            completion(false)
        } else {
            openURL(url)
            completion(true)
        }
    }
    public func revealFile(_ url: URL) { openURL(url.deletingLastPathComponent()) }
    public func share(_ items: [Any]) {}
    public func systemActivity(_ name: String, options: [String: [String]], completion: @escaping @MainActor ([String]?) -> Void) -> Bool { false }
    public func writeToPasteboard(_ items: [Any]) {}
    public func performHapticFeedback(_ feedback: SensoryFeedback) {}
    public func decodeImage(_ data: Data, scale: CGFloat) -> PlatformImage? { nil }
    public var supportsImageResizing: Bool { false }
    public var supportsShapeDrawingOptions: Bool { false }
    public var supportsSymbolPaint: Bool { false }
    public var supportsTextTypography: Bool { false }
    public var supportsTextInputBorderShape: Bool { false }
    public func decodeImage(_ data: Data, maxPixelSize: Int?) async -> PlatformImage? { decodeImage(data, scale: 1) }
    public func readPasteboard() -> [NSItemProvider] { [] }
    public func readPasteboardString() -> String? { nil }
    public func willCommit() {}
    public func didCommit() {}
    public func updateAccessibility(of view: AnyObject, node: RenderNode) {}
    public func reportUnsupported(_ name: String, path: ViewPath) {}
    public func usesHostEvent(_ name: String, path: ViewPath) {}
    public func presentFileDialog(_ request: FileDialogRequest, completion: @escaping @MainActor ([URL]?) -> Void) {
        completion(nil)
    }
    public func presentFileDialog(_ request: FileDialogRequest, onDismiss: @escaping @MainActor () -> Void, completion: @escaping @MainActor ([URL]?) -> Void) {
        presentFileDialog(request) { urls in
            onDismiss()
            completion(urls)
        }
    }
}

/// Panel customization set by `fileDialog…` modifiers.
public struct FileDialogOptions: Equatable, @unchecked Sendable {
    public var message: String?
    public var confirmationLabel: String?
    public var defaultDirectory: URL?
    public var showsHiddenFiles = false
    public var treatsPackagesAsDirectories = false
    public var showsFileExtensions: Bool?
    public var customizationID: String?
    public var importsUnresolvedAliases = false
    public var filenameLabel: String?
    /// Which URLs can be chosen (`fileDialogURLEnabled`).
    public var isURLEnabled: (@Sendable (URL) -> Bool)?

    public init() {}

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.message == rhs.message && lhs.confirmationLabel == rhs.confirmationLabel && lhs.defaultDirectory == rhs.defaultDirectory
            && lhs.showsHiddenFiles == rhs.showsHiddenFiles && lhs.treatsPackagesAsDirectories == rhs.treatsPackagesAsDirectories
            && lhs.showsFileExtensions == rhs.showsFileExtensions && lhs.customizationID == rhs.customizationID
            && lhs.importsUnresolvedAliases == rhs.importsUnresolvedAliases && lhs.filenameLabel == rhs.filenameLabel
            && (lhs.isURLEnabled == nil) == (rhs.isURLEnabled == nil)
    }
}

/// A native file panel request (`fileImporter` / `fileExporter`).
public struct FileDialogRequest: Equatable, Sendable {
    public enum Kind: Equatable, Sendable { case open, save }
    public var kind: Kind
    /// Allowed content type identifiers (empty: anything).
    public var contentTypes: [String]
    public var allowsMultipleSelection = false
    public var canChooseDirectories = false
    public var exportsFolder = false
    public var defaultFilename: String?
    /// Options from `fileDialogMessage`, `fileDialogDefaultDirectory`, ...
    public var options = FileDialogOptions()

    public init(kind: Kind, contentTypes: [String], allowsMultipleSelection: Bool = false, canChooseDirectories: Bool = false, defaultFilename: String? = nil) {
        self.kind = kind
        self.contentTypes = contentTypes
        self.allowsMultipleSelection = allowsMultipleSelection
        self.canChooseDirectories = canChooseDirectories
        self.defaultFilename = defaultFilename
    }
}

struct ControlDesignKey: EnvironmentKey { static let defaultValue = ControlDesign.classic }

extension EnvironmentValues {
    /// Set by the backend from the app's deployment target.
    public var _controlDesign: ControlDesign {
        get { self[ControlDesignKey.self] }
        set { self[ControlDesignKey.self] = newValue }
    }
}
