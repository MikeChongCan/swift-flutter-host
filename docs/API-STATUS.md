# How much of SwiftUI is there?

Made by `tools/api-status.sh`; do not edit by hand. Compared with the public, not deprecated SwiftUI API of iOS 27.0 (SwiftUI and SwiftUICore).

**Two different questions.** A name that is there compiles. That says nothing about whether Flutter draws it, or whether it behaves as Apple's.

## 1. Declared in the engine: does the code compile?

| | Declared |
|---|---|
| View modifiers, by name (`padding`) | **348 of 403 (86%)** |
| of these, modifiers that compile but **do nothing** | 44 |
| View modifiers, each form (`padding(_:_:)`) | 446 of 556 (80%) |
| Views (types that conform to `View`) | **90 of 120 (75%)** |
| All types and protocols | 485 of 726 (67%) |
| Their members: functions, properties, initializers | 2132 of 4645 (46%) |

A form counts when its name and argument labels are the same. Two forms that differ only in types count as one. Members that the engine gives in another way (for example from a protocol) count as missing, so the last row is a lower limit. The engine is read as built for macOS, plus the types and modifiers that it has only on other systems.

## 2. Drawn by Flutter: does it show?

**22 of 65** often used views and modifiers are taken without a report. This is a sample that we chose, not a share of the whole API. `StatusTests` measures it: it shows each one and collects what the Flutter backend reports as missing. No report does not prove that the picture is right.

| View or modifier | Flutter backend |
|---|---|
| Text | no report |
| Image(systemName:) | missing: image |
| Label | missing: image |
| Color | no report |
| Button, automatic style | missing: Button: buttonStyle automatic |
| Button, plain style | no report |
| TextField | no report |
| SecureField | no report |
| TextEditor | no report |
| Toggle | missing: accessibility, toggle |
| Slider | missing: accessibility, slider |
| Stepper | missing: image, shape |
| Picker | missing: Button: buttonStyle bordered, image |
| DatePicker | missing: datePicker |
| ProgressView | missing: shape |
| Menu | missing: Button: buttonStyle automatic, image |
| Link | no report |
| Divider | no report |
| Rectangle | missing: shape |
| Circle | missing: shape |
| RoundedRectangle | missing: shape |
| LinearGradient | missing: shape |
| Canvas | missing: drawing |
| VStack, HStack, ZStack | no report |
| Grid | no report |
| GeometryReader | no report |
| ForEach | no report |
| ScrollView | missing: scrollView |
| LazyVStack in ScrollView | missing: scrollView |
| List | missing: effect opacity, scrollView, shape |
| Form | missing: scrollView |
| NavigationStack | missing: effect opacity |
| TabView | missing: shape |
| frame, padding, offset | no report |
| background(Color) | missing: shape |
| overlay | no report |
| foregroundStyle(Color) | no report |
| font, bold | no report |
| italic | no report |
| underline | missing: Text: strikethrough, underline |
| lineLimit | no report |
| multilineTextAlignment | no report |
| opacity | missing: effect opacity |
| scaleEffect | missing: effect transform |
| rotationEffect | missing: effect transform |
| clipShape | missing: effect clip |
| cornerRadius | missing: effect clip |
| border | missing: shape |
| shadow | missing: effect shadow |
| blur | does nothing, see part 5 |
| mask | missing: effect mask, effect maskSource |
| disabled | no report |
| hidden | missing: effect opacity |
| onTapGesture | no report |
| onLongPressGesture | missing: gesture |
| gesture(DragGesture) | missing: gesture |
| contentShape | missing: effect contentShape |
| contextMenu | missing: effect opacity |
| sheet | missing: accessibility, effect clip, effect shadow, shape |
| alert | missing: Button: buttonStyle automatic, accessibility, effect shadow, shape |
| popover | missing: accessibility, effect contentShape, effect opacity, effect shadow, shape |
| toolbar | missing: effect opacity |
| searchable | missing: effect opacity |
| safeAreaInset | no report |
| accessibilityLabel | missing: accessibility |

## 3. View modifiers by topic

| Topic | Names declared |
|---|---|
| Accessibility | 33 of 39 (85%) |
| Navigation, tabs, toolbar | 28 of 39 (72%) |
| Sheets, alerts, menus, files | 33 of 34 (97%) |
| Lists and scrolling | 37 of 42 (88%) |
| Text, keyboard, input | 44 of 47 (94%) |
| Gestures, focus, drag, hover | 32 of 37 (86%) |
| Animation and transitions | 13 of 13 (100%) |
| Drawing and effects | 47 of 54 (87%) |
| Layout | 21 of 23 (91%) |
| Control styles | 28 of 28 (100%) |
| Life cycle, data, others | 32 of 47 (68%) |

## 4. Not declared

<details><summary>Modifiers, Accessibility: 6</summary>

`accessibilityIgnoresInvertColors`, `accessibilityShowsLargeContentViewer`, `speechAdjustedPitch`, `speechAlwaysIncludesPunctuation`, `speechAnnouncementsQueued`, `speechSpellsOutCharacters`

</details>

<details><summary>Modifiers, Navigation, tabs, toolbar: 11</summary>

`navigationLinkIndicatorVisibility`, `navigationTransition`, `searchDictationBehavior`, `tabBarMinimizeBehavior`, `tabViewBottomAccessory`, `tabViewCustomization`, `tabViewSearchActivation`, `toolbarMinimizationBehavior`, `toolbarMinimizationRestoration`, `toolbarMinimizationSafeAreaAdjustment`, `toolbarOverflowMenu`

</details>

<details><summary>Modifiers, Sheets, alerts, menus, files: 1</summary>

`presentationPlacement`

</details>

<details><summary>Modifiers, Lists and scrolling: 5</summary>

`listSectionIndexVisibility`, `listSectionMargins`, `scrollInputBehavior`, `sectionIndexLabel`, `swipeActionsContainer`

</details>

<details><summary>Modifiers, Text, keyboard, input: 3</summary>

`lineHeight`, `textInputBorderShape`, `textRenderer`

</details>

<details><summary>Modifiers, Gestures, focus, drag, hover: 5</summary>

`dropConfiguration`, `handGestureShortcut`, `onDropSessionUpdated`, `onPencilDoubleTap`, `onPencilSqueeze`

</details>

<details><summary>Modifiers, Drawing and effects: 7</summary>

`allowedDynamicRange`, `colorEffect`, `distortionEffect`, `glassEffectTransition`, `glassEffectUnion`, `layerEffect`, `materialActiveAppearance`

</details>

<details><summary>Modifiers, Layout: 2</summary>

`containerCornerOffset`, `layoutDirectionBehavior`

</details>

<details><summary>Modifiers, Life cycle, data, others: 15</summary>

`assistiveAccessNavigationIcon`, `attributedTextFormattingDefinition`, `contentToolbar`, `defaultAdaptableTabBarPlacement`, `defaultHoverEffect`, `defaultTabBarPlacement`, `defersSystemGestures`, `documentBrowserContextMenu`, `documentLaunchSubtitle`, `documentLaunchTitle`, `interactionActivityTrackingTag`, `itemProvider`, `paletteSelectionEffect`, `reorderContainer`, `sceneAccessory`

</details>

<details><summary>Views: 30</summary>

`DebugReplaceableView`, `DefaultDocumentGroupLaunchActions`, `DefaultGlassEffectShape`, `DocumentLaunchView`, `DynamicViewContent`, `EditButton`, `EditableCollectionContent`, `FillShapeView`, `GroupElementsOfContent`, `GroupSectionsOfContent`, `LabeledControlGroupContent`, `LabeledToolbarItemGroupContent`, `MeshGradient`, `MultiDatePicker`, `OffsetShape`, `OutlineSubgroupChildren`, `PresentedWindowContent`, `PreviewModifierContent`, `RotatedShape`, `RoundedRectangularShape`, `ScaledShape`, `ShapeView`, `StrokeBorderShapeView`, `StrokeShapeView`, `SubscriptionView`, `TextInputBorderShape`, `TransformedShape`, `TupleContent`, `UIViewControllerRepresentable`, `UIViewRepresentable`

</details>

<details><summary>Other types: 211</summary>

`AXChartDescriptorRepresentable`, `AccessibilityActionCategory`, `AccessibilityAttachmentModifier`, `AccessibilityCustomContentKey`, `AccessibilityRotorContent`, `AdaptableTabBarPlacement`, `Animatable()`, `AnimatableIgnored()`, `AnimatableValues`, `AnyGesture`, `AnyNavigationTransition`, `AnyScrollTargetBehavior`, `AnyTabContent`, `AssistiveAccess`, `AsymmetricTransition`, `AttributedTextFormatting`, `AttributedTextFormattingDefinition`, `AttributedTextValueConstraint`, `AutomaticHoverEffect`, `AutomaticNavigationTransition`, `AutomaticPresentationSizing`, `BorderedTextFieldStyle`, `ColorMatrix`, `ContentToolbarPlacement`, `ControlWidget`, `ControlWidgetConfiguration`, `ControlWidgetConfigurationBuilder`, `ControlWidgetTemplate`, `ControlWidgetTemplateBuilder`, `CrossFadeNavigationTransition`, `CustomHoverEffect`, `CustomPresentationDetent`, `DatePickerStyleConfiguration`, `DefaultToolbarItem`, `DisclosureTableRow`, `DismissBehavior`, `Document`, `DocumentBaseBox`, `DocumentConfiguration`, `DocumentCreationContext`, `DocumentCreationSource`, `DocumentGroupLaunchScene`, `DocumentLaunchGeometryProxy`, `DocumentReadConfiguration`, `DocumentReader`, `DocumentWriteConfiguration`, `DocumentWriter`, `DropConfiguration`, `DropSession`, `DynamicTableRowContent`, `EditActions`, `EditMode`, `EmptyContent`, `EmptyControlWidgetConfiguration`, `EmptyControlWidgetTemplate`, `EmptyHoverEffect`, `EmptyMatchedTransitionSourceConfiguration`, `EmptyTableRowContent`, `EmptyWidgetConfiguration`, `EnvironmentalModifier`, `ExternalNonInteractiveAccessory`, `FetchRequest`, `FetchedResults`, `FileWrapperDocumentReader`, `FileWrapperDocumentWriter`, `FillShapeStyle`, `FittedPresentationSizing`, `FixedTextVariant`, `FormPresentationSizing`, `GestureInputKinds`, `GestureStateGesture`, `GlassButtonStyle`, `GlassEffectTransition`, `GlassProminentButtonStyle`, `GridLayout`, `GroupedListStyle`, `HandGestureShortcut`, `HierarchicalShapeStyleModifier`, `HighlightHoverEffect`, `IdentityTransition`, `ImagePaint`, `IndexViewStyle`, `IndexedIdentifierCollection`, `InsetGroupedListStyle`, `InterfaceOrientation`, `ItemProviderTableRowModifier`, `LayoutDirectionBehavior`, `LiftHoverEffect`, `LimitedAvailabilityConfiguration`, `LinkShapeStyle`, `MatchedTransitionSourceConfiguration`, `MaterialActiveAppearance`, `MoveTransition`, `NavigationLinkPickerStyle`, `NavigationSplitViewStyleConfiguration`, `NavigationTransition`, `OffsetTransition`, `OnInsertTableRowModifier`, `OpacityTransition`, `PageIndexViewStyle`, `PagePresentationSizing`, `PageTabViewStyle`, `PaletteSelectionEffect`, `PencilDoubleTapGestureValue`, `PencilHoverPose`, `PencilPreferredAction`, `PencilSqueezeGesturePhase`, `PencilSqueezeGestureValue`, `PreferredColorSchemeKey`, `PresentationPlacement`, `PresentationSizingContext`, `PresentationSizingRoot`, `Preview(_:traits:_:body:)`, `Preview(_:traits:arguments:body:)`, `PreviewModifier`, `PushTransition`, `ReadableDocument`, `RectangleCornerInsets`, `ReorderDifference`, `ReorderableSingleCollectionIdentifier`, `RoundedRectangularShapeCorners`, `ScaleTransition`, `SceneAccessoryContent`, `ScrollContentOffsetAdjustmentBehavior`, `ScrollInputBehavior`, `ScrollInputKind`, `ScrollTarget`, `ScrollTargetBehaviorContext`, `ScrollTargetBehaviorProperties`, `ScrollTargetBehaviorPropertiesContext`, `SectionedFetchRequest`, `SectionedFetchResults`, `SelectionShapeStyle`, `Shader`, `ShaderFunction`, `ShaderLibrary`, `ShapeRole`, `SizeDependentTextVariant`, `SlideTransition`, `SliderTick`, `SliderTickBuilder`, `SliderTickContent`, `SliderTickContentForEach`, `SpacerSizing`, `SpatialEventCollection`, `SpatialEventGesture`, `State()`, `State(initialValue:)`, `State(wrappedValue:)`, `SymbolEffectTransition`, `SystemFormatStyle`, `TabBarMinimizeBehavior`, `TabBarPlacement`, `TabContent`, `TabContentBuilder`, `TabCustomizationBehavior`, `TabPlacement`, `TabSearchActivation`, `TabSectionExpansion`, `TabViewBottomAccessoryPlacement`, `TabViewCustomization`, `TableColumnAlignment`, `TableColumnContent`, `TableColumnCustomization`, `TableColumnCustomizationBehavior`, `TableForEachContent`, `TableHeaderRowContent`, `TableOutlineGroupContent`, `TableStyleConfiguration`, `TabsPickerStyle`, `TextAttribute`, `TextEditorStyleConfiguration`, `TextInputDictationActivation`, `TextInputDictationBehavior`, `TextProxy`, `TextRenderer`, `TextVariantPreference`, `TimeDataSource`, `ToolbarCustomizationBehavior`, `ToolbarCustomizationOptions`, `ToolbarItemVisibilityPriority`, `ToolbarLabelStyle`, `ToolbarMinimizationBehavior`, `ToolbarMinimizationRestoration`, `ToolbarMinimizationSafeAreaAdjustment`, `ToolbarOverflowMenu`, `ToolbarTitleMenu`, `TupleSliderTickContent`, `TupleTableColumnContent`, `TupleTableRowContent`, `UIApplicationDelegateAdaptor`, `UIGestureRecognizerRepresentable`, `UIGestureRecognizerRepresentableContext`, `UIGestureRecognizerRepresentableCoordinateSpaceConverter`, `UIHostingConfiguration`, `UIHostingController`, `UIHostingControllerSizingOptions`, `UIHostingSceneDelegate`, `UITraitBridgedEnvironmentKey`, `UIViewControllerRepresentableContext`, `UIViewRepresentableContext`, `URLDocumentConfiguration`, `WheelDatePickerStyle`, `Widget`, `WidgetBundle`, `WidgetBundleBuilder`, `WidgetConfiguration`, `WindowBackgroundShapeStyle`, `WindowManagerRole`, `WritableDocument`, `ZoomNavigationTransition`

</details>

<details><summary>Modifiers that are there, but not in every form: 34</summary>

`accessibilityActions`, `accessibilityActivationPoint`, `accessibilityDragPoint`, `accessibilityDropPoint`, `accessibilityHint`, `accessibilityInputLabels`, `accessibilityLabel`, `accessibilityRotor`, `accessibilityValue`, `allowsWindowActivationEvents`, `backgroundExtensionEffect`, `backgroundPreferenceValue`, `contextMenu`, `dragContainer`, `draggable`, `dropDestination`, `fileExporter`, `fileMover`, `gesture`, `hoverEffect`, `ignoresSafeArea`, `matchedTransitionSource`, `navigationDocument`, `onLongPressGesture`, `onOpenURL`, `onTapGesture`, `overlayPreferenceValue`, `presentationDetents`, `searchFocused`, `searchable`, `swipeActions`, `task`, `transaction`, `userActivity`

</details>

## 5. Declared, but without any effect

The engine takes these and gives the view back unchanged, without a word. That breaks our rule "never silent"; each one needs a report or an implementation. On a phone or a PC some of them have nothing to do.

<details><summary>Modifiers: 44</summary>

`accessibilityChartDescriptor`, `backgroundExtensionEffect`, `blur`, `compositingGroup`, `dragConfiguration`, `dragContainer`, `dragContainerSelection`, `drawingGroup`, `flipsForRightToLeftLayoutDirection`, `geometryGroup`, `glassEffectID`, `handlesExternalEvents`, `hoverEffect`, `hoverEffectDisabled`, `ignoresSafeArea`, `indexViewStyle`, `invalidatableContent`, `matchedTransitionSource`, `menuActionDismissBehavior`, `menuOrder`, `navigationBarBackButtonHidden`, `navigationBarTitleDisplayMode`, `presentationBackgroundInteraction`, `presentationCompactAdaptation`, `presentationContentInteraction`, `presentationDetents`, `presentationDragIndicator`, `scrollEdgeEffectHidden`, `scrollEdgeEffectStyle`, `scrollTargetLayout`, `searchPresentationToolbarBehavior`, `searchSelection`, `searchToolbarBehavior`, `springLoadingBehavior`, `submitLabel`, `symbolColorRenderingMode`, `symbolVariableValueMode`, `textScale`, `textSelectionAffinity`, `toolbarRole`, `toolbarTitleDisplayMode`, `toolbarTitleMenu`, `typesettingLanguage`, `writingDirection`

</details>
