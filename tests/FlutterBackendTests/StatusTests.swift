import CHost
import Foundation
import Testing
@testable import FlutterBackend
import SwiftUIPhotosUI
import SwiftUIQuickLook
import SwiftUIUIKit
import _SwiftUICore

@MainActor private final class AnyText: TextMeasuring {
    func measure(_ text: [UInt8], width: CGFloat) -> TextSize? { TextSize(width: 100, height: 20, firstBaseline: 15, lineHeight: 20) }
}

private struct Sample { let name: String, view: @MainActor () -> AnyView }

/// Often used views and modifiers, each alone on the screen. What does the backend itself report as missing?
/// An empty answer does not prove that the picture is right, only that nothing was refused.
@MainActor private let samples: [Sample] = {
    var all: [Sample] = []
    func add<V: View>(_ name: String, @ViewBuilder _ view: @escaping @MainActor () -> V) { all.append(Sample(name: name) { AnyView(view()) }) }
    let on = Binding.constant(true), text = Binding.constant("a"), number = Binding.constant(0.5), one = Binding.constant(1), date = Binding.constant(Date(timeIntervalSince1970: 0))

    add("Text") { Text("a") }
    add("Image(systemName:)") { Image(systemName: "star") }
    add("Image(systemName:), not in our table") { Image(systemName: "nothing") }
    add("Image, in the asset catalog") { Image("picture") }
    add("Image, resizable, aspectRatio") { Image("picture").resizable().aspectRatio(contentMode: .fit) }
    add("Image, resizable(capInsets:)") { Image("picture").resizable(capInsets: EdgeInsets(top: 1, leading: 1, bottom: 1, trailing: 1)) }
    add("Image, not in the asset catalog") { Image("nothing") }
    add("Label") { Label("a", systemImage: "star") }
    add("Color") { Color.red }
    add("Button, automatic style") { Button("a") {} }
    add("Button, destructive role") { Button("a", role: .destructive) {} }
    add("Button, tint") { Button("a") {}.tint(.red) }
    add("Button, a style of the app") { Button("a") {}.buttonStyle(OwnStyle()) }
    add("Button, bordered style") { Button("a") {}.buttonStyle(.bordered) }
    add("Button, bordered prominent style") { Button("a") {}.buttonStyle(.borderedProminent) }
    add("Button, glass style") { Button("a") {}.buttonStyle(.glass) }
    add("Button, glass prominent style") { Button("a") {}.buttonStyle(.glassProminent) }
    add("Button, plain style") { Button("a") {}.buttonStyle(.plain) }
    add("TextField") { TextField("a", text: text) }
    add("SecureField") { SecureField("a", text: text) }
    add("TextEditor") { TextEditor(text: text) }
    add("Toggle") { Toggle("a", isOn: on) }
    add("Slider") { Slider(value: number) }
    add("Stepper") { Stepper("a", value: one) }
    add("Picker") { Picker("a", selection: one) { Text("1").tag(1); Text("2").tag(2) } }
    add("pickerStyle navigationLink") { NavigationStack { Picker("a", selection: one) { Text("1").tag(1) }.pickerStyle(.navigationLink) } }
    add("DatePicker") { DatePicker("a", selection: date) }
    add("ProgressView") { ProgressView(value: 0.5) }
    add("Menu") { Menu("a") { Button("b") {} } }
    add("Link") { Link("a", destination: URL(string: "https://example.com")!) }
    add("Divider") { VStack { Text("a"); Divider(); Text("b") } }
    add("Rectangle") { Rectangle() }
    add("Circle") { Circle() }
    add("RoundedRectangle") { RoundedRectangle(cornerRadius: 8) }
    add("stroke, strokeBorder") { Circle().stroke(.red, lineWidth: 2, antialiased: true); Capsule().strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [3, 2])) }
    add("LinearGradient") { LinearGradient(colors: [.red, .blue], startPoint: .top, endPoint: .bottom) }
    add("MeshGradient") {
        MeshGradient(width: 2, height: 2, points: [.init(0, 0), .init(1, 0), .init(0, 1), .init(1, 1)],
                     colors: [.red, .green, .blue, .white])
    }
    add("Canvas") { Canvas { context, size in context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.red)) } }

    add("VStack, HStack, ZStack") { VStack { HStack { Text("a"); Spacer(); Text("b") }; ZStack { Color.red; Text("c") } } }
    add("Grid") { Grid { GridRow { Text("a"); Text("b") } } }
    add("GeometryReader") { GeometryReader { Text("\($0.size.width)") } }
    add("ForEach") { ForEach(0..<3) { Text("\($0)") } }
    add("ScrollView") { ScrollView { Text("a") } }
    add("LazyVStack in ScrollView") { ScrollView { LazyVStack { ForEach(0..<30) { Text("\($0)") } } } }
    add("List") { List { Text("a"); Text("b") } }
    add("List, insetGrouped style") { List { Text("a") }.listStyle(.insetGrouped) }
    add("Section, footer") { List { Section { Text("a") } footer: { Text("b") } } }
    add("Section, isExpanded") { List { Section(isExpanded: on) { Text("a") } header: { Text("b") } } }
    add("Form") { Form { Text("a") } }
    add("NavigationStack") { NavigationStack { Text("a").navigationTitle("b") } }
    add("TabView") { TabView { Text("a").tabItem { Text("b") } } }

    add("frame, padding, offset") { Text("a").frame(width: 80, height: 40).padding(8).offset(x: 3, y: 4) }
    add("background(Color)") { Text("a").background(Color.red) }
    add("overlay") { Color.red.overlay { Text("a") } }
    add("foregroundStyle(Color)") { Text("a").foregroundStyle(.red) }
    add("font, bold") { Text("a").font(.title).bold() }
    add("italic") { Text("a").italic() }
    add("underline") { Text("a").underline() }
    add("strikethrough") { Text("a").strikethrough(true, color: .red) }
    add("lineLimit") { Text("a").lineLimit(1) }
    add("multilineTextAlignment") { Text("a").multilineTextAlignment(.center) }
    add("opacity") { Text("a").opacity(0.5) }
    add("scaleEffect") { Text("a").scaleEffect(2) }
    add("rotationEffect") { Text("a").rotationEffect(.degrees(20)) }
    add("transformEffect") { Text("a").transformEffect(CGAffineTransform(translationX: 4, y: 1)) }
    add("rotation3DEffect") { Text("a").rotation3DEffect(.degrees(45), axis: (0, 1, 0)) }
    add("clipShape") { Color.red.clipShape(Circle()) }
    add("cornerRadius") { Color.red.cornerRadius(8) }
    add("border") { Text("a").border(Color.red) }
    add("shadow") { Color.red.shadow(radius: 4) }
    add("blur") { Text("a").blur(radius: 4) }
    add("mask") { Color.red.mask { Text("a") } }
    add("compositingGroup") { Color.red.compositingGroup() }
    add("drawingGroup") { Text("a").drawingGroup() }
    add("blendMode, multiply") { Color.blue.blendMode(.multiply) }
    add("blendMode, plusDarker") { Color.blue.blendMode(.plusDarker) }
    add("TimelineView") { TimelineView(.animation(paused: true)) { _ in Color.green } }
    add("disabled") { Button("a") {}.buttonStyle(.plain).disabled(true) }
    add("hidden") { Text("a").hidden() }
    add("onTapGesture") { Text("a").onTapGesture {} }
    add("onLongPressGesture") { Text("a").onLongPressGesture {} }
    add("gesture(DragGesture)") { Text("a").gesture(DragGesture()) }
    add("gesture(SpatialEventGesture)") { Text("a").gesture(AnyGesture(SpatialEventGesture())) }
    add("onTapGesture(inputKinds:)") { Text("a").onTapGesture(inputKinds: .pointer) { _ in } }
    add("allowsHitTesting") { Text("a").allowsHitTesting(false) }
    add("contentShape") { Text("a").contentShape(Rectangle()).onTapGesture {} }
    add("contextMenu") { Text("a").contextMenu { Button("b") {} } }
    add("onHover") { Text("a").onHover { _ in } }
    add("onDrag") { Text("a").onDrag { NSItemProvider() } }
    add("dropDestination") { Text("a").dropDestination(for: String.self) { _, _ in true } }
    add("onKeyPress") { Text("a").onKeyPress(.return) { .handled } }
    add("keyboardShortcut") { Button("a") {}.keyboardShortcut("a") }
    add("help") { Text("a").help("b") }
    add("onOpenURL") { Text("a").onOpenURL { _ in } }
    add("refreshable") { ScrollView { Text("a") }.refreshable {} }
    add("List, onMove") { List { ForEach(0..<2) { Text("\($0)") }.onMove { _, _ in } } }
    add("List, swipeActions") { List { Text("a").swipeActions { Button("b") {} } } }
    add("preferredColorScheme") { Text("a").preferredColorScheme(.dark) }
    add("sheet") { Text("a").sheet(isPresented: on) { Text("b") } }
    add("alert") { Text("a").alert("b", isPresented: on) { Button("c") {} } }
    add("popover") { Text("a").popover(isPresented: on) { Text("b") } }
    add("toolbar") { NavigationStack { Text("a").toolbar { Button("b") {} } } }
    add("searchable") { NavigationStack { Text("a").searchable(text: text) } }
    add("navigationBarTitleDisplayMode") { NavigationStack { Text("a").navigationBarTitleDisplayMode(.inline) } }
    add("navigationBarBackButtonHidden") { NavigationStack { Text("a").navigationBarBackButtonHidden() } }
    add("presentationDetents") { Text("a").sheet(isPresented: on) { Text("b").presentationDetents([.medium, .large]) } }
    add("presentationDragIndicator") { Text("a").sheet(isPresented: on) { Text("b").presentationDragIndicator(.visible) } }
    add("submitLabel") { TextField("a", text: text).submitLabel(.done) }
    add("ignoresSafeArea") { Color.red.ignoresSafeArea() }
    add("scrollTargetLayout") { ScrollView { VStack { Text("a") }.scrollTargetLayout() } }
    add("scrollTargetBehavior") { ScrollView { VStack { Text("a") }.scrollTargetLayout() }.scrollTargetBehavior(.viewAligned) }
    add("scrollPosition") { ScrollView { Text("a").id(1) }.scrollPosition(id: Binding<Int?>.constant(1)) }
    add("safeAreaInset") { Text("a").safeAreaInset(edge: .bottom) { Text("b") } }
    add("accessibilityLabel") { Text("a").accessibilityLabel("b") }
    add("accessibilityValue, accessibilityHint") { Text("a").accessibilityValue("b").accessibilityHint("c") }
    add("accessibilityAddTraits") { Text("a").accessibilityAddTraits(.isHeader) }
    add("accessibilityShowsLargeContentViewer") { Text("a").accessibilityShowsLargeContentViewer() }
    add("accessibilityHidden") { Text("a").accessibilityHidden(true) }
    add("accessibilityElement") { HStack { Text("a"); Text("b") }.accessibilityElement(children: .combine) }
    add("accessibilityAction") { Text("a").accessibilityAction(named: "b") {} }
    add("accessibilityAdjustableAction") { Text("a").accessibilityAdjustableAction { _ in } }
    add("accessibilityCustomContent") { Text("a").accessibilityCustomContent("b", Text("c")) }
    add("accessibilityInputLabels") { Text("a").accessibilityInputLabels(["b"]) }
    // What an app for iOS uses of UIKit in a view.
    add("UIKit: Color(uiColor:)") { Color(uiColor: .secondarySystemBackground) }
    add("UIKit: Image(uiImage:)") { Image(uiImage: UIImage(data: Data("GIF89a".utf8) + [5, 0, 7, 0])!) }
    // Services, as on Android: what they ask of the system is in ServiceTests.
    add("openURL") { Doing { $0.openURL(URL(string: "https://example.com")!) } }
    add("sensoryFeedback") { Feedback(feedback: .success) }
    add("UIKit: UIApplication.open, openSettingsURLString") { Doing { _ in
        UIApplication.shared.open(URL(string: "https://example.com")!)
        UIApplication.shared.open(URL(string: UIApplication.openSettingsURLString)!)
    } }
    add("UIKit: UIPasteboard.string") { Doing { _ in UIPasteboard.general.string = UIPasteboard.general.string ?? "a" } }
    add("UIKit: UIFeedbackGenerator") { Doing { _ in
        UIImpactFeedbackGenerator(style: .soft).impactOccurred()
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        UISelectionFeedbackGenerator().selectionChanged()
    } }
    add("PhotosUI: PhotosPicker") { PhotosPicker(selection: .constant(nil), matching: .images) { Text("a") } }
    add("PhotosUI: photosPicker(isPresented:)") { Text("a").photosPicker(isPresented: on, selection: .constant(nil)) }
    add("QuickLook: quickLookPreview") { Text("a").quickLookPreview(.constant(URL(fileURLWithPath: "/a.pdf"))) }
    add("UIKit: UIViewRepresentable, shows nothing") { NativeView(color: .clear) }
    add("UIKit: UIViewRepresentable, shows something") { NativeView(color: .systemRed) }
    return all
}()

/// Does something when it appears.
private struct Doing: View {
    @Environment(\.self) private var environment
    let action: @MainActor (EnvironmentValues) -> Void
    var body: some View { Text("a").onAppear { action(environment) } }
}

private struct Feedback: View {
    @State private var count = 0
    let feedback: SensoryFeedback
    var body: some View { Text("a").sensoryFeedback(feedback, trigger: count).onAppear { count += 1 } }
}

private struct NativeView: UIViewRepresentable {
    let color: UIColor
    func makeUIView(context: Context) -> UIView { UIView() }
    func updateUIView(_ view: UIView, context: Context) { view.backgroundColor = color }
}

private struct OwnStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label.opacity(configuration.isPressed ? 0.5 : 1) }
}

@Suite(.serialized) @MainActor struct StatusTests {
    /// The file must say what the code does. To write it again: STATUS_FILE=write swift test --filter StatusTests
    @Test func theStatusFileIsUpToDate() throws {
        let log = HostLog.write
        defer { HostLog.write = log }
        nonisolated(unsafe) var lines: [String] = []
        HostLog.write = { lines.append($0) }
        let measurer = AnyText()
        var result = "view or modifier\treported as missing\n"
        for sample in samples {
            lines = []
            let session = Session(id: 9, measurer: measurer, images: ["picture": CatalogImage(size: CGSize(width: 30, height: 20))], size: CGSize(width: 300, height: 600), pixelRatio: 2, time: 100, phase: .active) {
                ($0 as! FlutterBackend).system = SystemServices(
                    open: { $1(.done) }, openFile: { $1(.done) }, writeText: { _ in .done }, readText: { (.done, "a") }, pickMedia: { _, _ in .done }, hasAppSettings: true, hasNotificationHaptics: true)
                return ViewGraph(rootView: sample.view(), backend: $0)
            }
            for time in [100.0, 100.5, 101] { session.frame(time: time, size: CGSize(width: 300, height: 600), pixelRatio: 2) }
            let missing = Set(lines.compactMap { $0.split(separator: " at ").first.map(String.init) }.filter { $0.hasPrefix("unsupported ") }.map { String($0.dropFirst(12)) })
            result += "\(sample.name)\t\(missing.sorted().joined(separator: ", "))\n"
        }
        let file = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../docs/flutter-status.tsv").standardized
        if ProcessInfo.processInfo.environment["STATUS_FILE"] == "write" { try result.write(to: file, atomically: true, encoding: .utf8) }
        #expect(try String(contentsOf: file, encoding: .utf8) == result)
    }
}
