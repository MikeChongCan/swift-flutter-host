extension Label where Title == Text, Icon == Image {
    public init(_ title: LocalizedStringKey, image: String) {
        self.init(title: { Text(title) }, icon: { Image(image) })
    }
}

extension Button where Label == _SwiftUICore.Label<Text, Image> {
    public init(_ title: LocalizedStringKey, image: String, action: @escaping @MainActor () -> Void) {
        self.init(action: action) { Label(title, image: image) }
    }

    @_disfavoredOverload public init<S: StringProtocol>(_ title: S, image: String, action: @escaping @MainActor () -> Void) {
        self.init(action: action) { Label(title, image: image) }
    }

    public init(_ title: LocalizedStringKey, image: String, role: ButtonRole?, action: @escaping @MainActor () -> Void) {
        self.init(role: role, action: action) { Label(title, image: image) }
    }

    @_disfavoredOverload public init<S: StringProtocol>(_ title: S, image: String, role: ButtonRole?, action: @escaping @MainActor () -> Void) {
        self.init(role: role, action: action) { Label(title, image: image) }
    }
}

extension Toggle where Label == _SwiftUICore.Label<Text, Image> {
    public init(_ title: LocalizedStringKey, image: String, isOn: Binding<Bool>) {
        self.init(isOn: isOn) { Label(title, image: image) }
    }

    @_disfavoredOverload public init<S: StringProtocol>(_ title: S, image: String, isOn: Binding<Bool>) {
        self.init(isOn: isOn) { Label(title, image: image) }
    }

    public init<C: RandomAccessCollection>(_ title: LocalizedStringKey, image: String, sources: C, isOn: KeyPath<C.Element, Binding<Bool>>) {
        self.init(sources: sources, isOn: isOn) { Label(title, image: image) }
    }

    @_disfavoredOverload public init<S: StringProtocol, C: RandomAccessCollection>(_ title: S, image: String, sources: C, isOn: KeyPath<C.Element, Binding<Bool>>) {
        self.init(sources: sources, isOn: isOn) { Label(title, image: image) }
    }

    public init<C: RandomAccessCollection>(_ title: LocalizedStringKey, systemImage: String, sources: C, isOn: KeyPath<C.Element, Binding<Bool>>) {
        self.init(sources: sources, isOn: isOn) { Label(title, systemImage: systemImage) }
    }

    @_disfavoredOverload public init<S: StringProtocol, C: RandomAccessCollection>(_ title: S, systemImage: String, sources: C, isOn: KeyPath<C.Element, Binding<Bool>>) {
        self.init(sources: sources, isOn: isOn) { Label(title, systemImage: systemImage) }
    }
}

extension Menu where Label == _SwiftUICore.Label<Text, Image> {
    public init(_ title: LocalizedStringKey, image: String, @ViewBuilder content: () -> Content) {
        self.init(content: content) { Label(title, image: image) }
    }

    @_disfavoredOverload public init<S: StringProtocol>(_ title: S, image: String, @ViewBuilder content: () -> Content) {
        self.init(content: content) { Label(title, image: image) }
    }

    public init(_ title: LocalizedStringKey, image: String, @ViewBuilder content: () -> Content, primaryAction: @escaping @MainActor () -> Void) {
        self.init(content: content, label: { Label(title, image: image) }, primaryAction: primaryAction)
    }

    @_disfavoredOverload public init<S: StringProtocol>(_ title: S, image: String, @ViewBuilder content: () -> Content, primaryAction: @escaping @MainActor () -> Void) {
        self.init(content: content, label: { Label(title, image: image) }, primaryAction: primaryAction)
    }
}

extension ContentUnavailableView where Label == _SwiftUICore.Label<Text, Image>, Description == Text?, Actions == EmptyView {
    public init(_ title: LocalizedStringKey, image: String, description: Text? = nil) {
        self.init(label: { Label(title, image: image) }, description: { description })
    }

    @_disfavoredOverload public init<S: StringProtocol>(_ title: S, image: String, description: Text? = nil) {
        self.init(label: { Label(title, image: image) }, description: { description })
    }
}

extension ShareLink where Label == _SwiftUICore.Label<Text, Image> {
    public init<C: RandomAccessCollection>(_ title: LocalizedStringKey, items: C, subject: Text? = nil, message: Text? = nil) {
        self.init(items: items, subject: subject, message: message) { Label(title, systemImage: "square.and.arrow.up") }
    }

    @_disfavoredOverload public init<S: StringProtocol, C: RandomAccessCollection>(_ title: S, items: C, subject: Text? = nil, message: Text? = nil) {
        self.init(items: items, subject: subject, message: message) { Label(title, systemImage: "square.and.arrow.up") }
    }

    public init<C: RandomAccessCollection, I, A>(_ title: LocalizedStringKey, items: C, subject: Text? = nil, message: Text? = nil, preview: (C.Element) -> SharePreview<I, A>) {
        self.init(items: items, subject: subject, message: message, preview: preview) { Label(title, systemImage: "square.and.arrow.up") }
    }

    @_disfavoredOverload public init<S: StringProtocol, C: RandomAccessCollection, I, A>(_ title: S, items: C, subject: Text? = nil, message: Text? = nil, preview: (C.Element) -> SharePreview<I, A>) {
        self.init(items: items, subject: subject, message: message, preview: preview) { Label(title, systemImage: "square.and.arrow.up") }
    }
}
