// Keep the label builders on the picker so every style shares one selection context.
extension Picker {
    public init(selection: Binding<SelectionValue>, @ViewBuilder content: () -> Content,
                @ViewBuilder label: () -> Label, @ViewBuilder currentValueLabel: () -> some View) {
        self.init(selection: selection, content: content, label: label)
        self.currentValueLabel = AnyView(currentValueLabel())
    }

    public init<C: RandomAccessCollection>(sources: C, selection: KeyPath<C.Element, Binding<SelectionValue>>,
                                            @ViewBuilder content: () -> Content, @ViewBuilder label: () -> Label,
                                            @ViewBuilder currentValueLabel: () -> some View) {
        self.init(sources: sources, selection: selection, content: content, label: label)
        self.currentValueLabel = AnyView(currentValueLabel())
    }
}

extension Picker where Label == Text {
    public init(_ title: LocalizedStringKey, selection: Binding<SelectionValue>,
                @ViewBuilder content: () -> Content, @ViewBuilder currentValueLabel: () -> some View) {
        self.init(selection: selection, content: content, label: { Text(title) }, currentValueLabel: currentValueLabel)
    }

    @_disfavoredOverload public init<S: StringProtocol>(_ title: S, selection: Binding<SelectionValue>,
                @ViewBuilder content: () -> Content, @ViewBuilder currentValueLabel: () -> some View) {
        self.init(selection: selection, content: content, label: { Text(title) }, currentValueLabel: currentValueLabel)
    }

    public init<C: RandomAccessCollection>(_ title: LocalizedStringKey, sources: C, selection: KeyPath<C.Element, Binding<SelectionValue>>,
                @ViewBuilder content: () -> Content) {
        self.init(sources: sources, selection: selection, content: content, label: { Text(title) })
    }

    @_disfavoredOverload public init<S: StringProtocol, C: RandomAccessCollection>(_ title: S, sources: C, selection: KeyPath<C.Element, Binding<SelectionValue>>,
                @ViewBuilder content: () -> Content) {
        self.init(sources: sources, selection: selection, content: content, label: { Text(title) })
    }

    public init<C: RandomAccessCollection>(_ title: LocalizedStringKey, sources: C, selection: KeyPath<C.Element, Binding<SelectionValue>>,
                @ViewBuilder content: () -> Content, @ViewBuilder currentValueLabel: () -> some View) {
        self.init(sources: sources, selection: selection, content: content, label: { Text(title) }, currentValueLabel: currentValueLabel)
    }

    @_disfavoredOverload public init<S: StringProtocol, C: RandomAccessCollection>(_ title: S, sources: C, selection: KeyPath<C.Element, Binding<SelectionValue>>,
                @ViewBuilder content: () -> Content, @ViewBuilder currentValueLabel: () -> some View) {
        self.init(sources: sources, selection: selection, content: content, label: { Text(title) }, currentValueLabel: currentValueLabel)
    }
}

extension Picker where Label == _SwiftUICore.Label<Text, Image> {
    public init(_ title: LocalizedStringKey, image: String, selection: Binding<SelectionValue>,
                @ViewBuilder content: () -> Content) {
        self.init(selection: selection, content: content, label: { Label(title, image: image) })
    }

    @_disfavoredOverload public init<S: StringProtocol>(_ title: S, image: String, selection: Binding<SelectionValue>,
                @ViewBuilder content: () -> Content) {
        self.init(selection: selection, content: content, label: { Label(title, image: image) })
    }

    public init(_ title: LocalizedStringKey, image: String, selection: Binding<SelectionValue>,
                @ViewBuilder content: () -> Content, @ViewBuilder currentValueLabel: () -> some View) {
        self.init(selection: selection, content: content, label: { Label(title, image: image) }, currentValueLabel: currentValueLabel)
    }

    @_disfavoredOverload public init<S: StringProtocol>(_ title: S, image: String, selection: Binding<SelectionValue>,
                @ViewBuilder content: () -> Content, @ViewBuilder currentValueLabel: () -> some View) {
        self.init(selection: selection, content: content, label: { Label(title, image: image) }, currentValueLabel: currentValueLabel)
    }

    public init<C: RandomAccessCollection>(_ title: LocalizedStringKey, image: String, sources: C, selection: KeyPath<C.Element, Binding<SelectionValue>>,
                @ViewBuilder content: () -> Content) {
        self.init(sources: sources, selection: selection, content: content, label: { Label(title, image: image) })
    }

    @_disfavoredOverload public init<S: StringProtocol, C: RandomAccessCollection>(_ title: S, image: String, sources: C, selection: KeyPath<C.Element, Binding<SelectionValue>>,
                @ViewBuilder content: () -> Content) {
        self.init(sources: sources, selection: selection, content: content, label: { Label(title, image: image) })
    }

    public init<C: RandomAccessCollection>(_ title: LocalizedStringKey, image: String, sources: C, selection: KeyPath<C.Element, Binding<SelectionValue>>,
                @ViewBuilder content: () -> Content, @ViewBuilder currentValueLabel: () -> some View) {
        self.init(sources: sources, selection: selection, content: content, label: { Label(title, image: image) }, currentValueLabel: currentValueLabel)
    }

    @_disfavoredOverload public init<S: StringProtocol, C: RandomAccessCollection>(_ title: S, image: String, sources: C, selection: KeyPath<C.Element, Binding<SelectionValue>>,
                @ViewBuilder content: () -> Content, @ViewBuilder currentValueLabel: () -> some View) {
        self.init(sources: sources, selection: selection, content: content, label: { Label(title, image: image) }, currentValueLabel: currentValueLabel)
    }

    public init(_ title: LocalizedStringKey, systemImage: String, selection: Binding<SelectionValue>,
                @ViewBuilder content: () -> Content) {
        self.init(selection: selection, content: content, label: { Label(title, systemImage: systemImage) })
    }

    @_disfavoredOverload public init<S: StringProtocol>(_ title: S, systemImage: String, selection: Binding<SelectionValue>,
                @ViewBuilder content: () -> Content) {
        self.init(selection: selection, content: content, label: { Label(title, systemImage: systemImage) })
    }

    public init(_ title: LocalizedStringKey, systemImage: String, selection: Binding<SelectionValue>,
                @ViewBuilder content: () -> Content, @ViewBuilder currentValueLabel: () -> some View) {
        self.init(selection: selection, content: content, label: { Label(title, systemImage: systemImage) }, currentValueLabel: currentValueLabel)
    }

    @_disfavoredOverload public init<S: StringProtocol>(_ title: S, systemImage: String, selection: Binding<SelectionValue>,
                @ViewBuilder content: () -> Content, @ViewBuilder currentValueLabel: () -> some View) {
        self.init(selection: selection, content: content, label: { Label(title, systemImage: systemImage) }, currentValueLabel: currentValueLabel)
    }

    public init<C: RandomAccessCollection>(_ title: LocalizedStringKey, systemImage: String, sources: C, selection: KeyPath<C.Element, Binding<SelectionValue>>,
                @ViewBuilder content: () -> Content) {
        self.init(sources: sources, selection: selection, content: content, label: { Label(title, systemImage: systemImage) })
    }

    @_disfavoredOverload public init<S: StringProtocol, C: RandomAccessCollection>(_ title: S, systemImage: String, sources: C, selection: KeyPath<C.Element, Binding<SelectionValue>>,
                @ViewBuilder content: () -> Content) {
        self.init(sources: sources, selection: selection, content: content, label: { Label(title, systemImage: systemImage) })
    }

    public init<C: RandomAccessCollection>(_ title: LocalizedStringKey, systemImage: String, sources: C, selection: KeyPath<C.Element, Binding<SelectionValue>>,
                @ViewBuilder content: () -> Content, @ViewBuilder currentValueLabel: () -> some View) {
        self.init(sources: sources, selection: selection, content: content, label: { Label(title, systemImage: systemImage) }, currentValueLabel: currentValueLabel)
    }

    @_disfavoredOverload public init<S: StringProtocol, C: RandomAccessCollection>(_ title: S, systemImage: String, sources: C, selection: KeyPath<C.Element, Binding<SelectionValue>>,
                @ViewBuilder content: () -> Content, @ViewBuilder currentValueLabel: () -> some View) {
        self.init(sources: sources, selection: selection, content: content, label: { Label(title, systemImage: systemImage) }, currentValueLabel: currentValueLabel)
    }
}
