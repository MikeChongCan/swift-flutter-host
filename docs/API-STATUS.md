# How much of SwiftUI is there?

Made by `tools/api-status.sh`; do not edit by hand. Compared with the public, not deprecated SwiftUI API of iOS 27.0 (SwiftUI and SwiftUICore).

**Two different questions.** A name that is there compiles. That says nothing about whether Flutter draws it, or whether it behaves as Apple's.

## 1. Declared in the engine: does the code compile?

| | Declared |
|---|---|
| View modifiers, by name (`padding`) | **348 of 403 (86%)** |
| of these, modifiers that compile but **do nothing** | 44, of which 42 are reported to the app |
| View modifiers, each form (`padding(_:_:)`) | 446 of 556 (80%) |
| Views (types that conform to `View`) | **90 of 120 (75%)** |
| All types and protocols | 487 of 726 (67%) |
| Their members: functions, properties, initializers | 2146 of 4645 (46%) |

A form counts when its name and argument labels are the same. Two forms that differ only in types count as one. Members that the engine gives in another way (for example from a protocol) count as missing, so the last row is a lower limit. The engine is read as built for macOS, plus the types and modifiers that it has only on other systems.

## 2. Drawn by Flutter: does it show?

**69 of 120** often used views and modifiers are taken without a report. This is a sample that we chose, not a share of the whole API. `StatusTests` measures it: it shows each one and collects what the Flutter backend reports as missing. No report does not prove that the picture is right.

| View or modifier | Flutter backend |
|---|---|
| Text | no report |
| Image(systemName:) | no report |
| Image(systemName:), not in our table | missing: image nothing |
| Image, in the asset catalog | no report |
| Image, resizable, aspectRatio | no report |
| Image, resizable(capInsets:) | missing: resizable capInsets or tile |
| Image, not in the asset catalog | missing: image nothing |
| Label | no report |
| Color | no report |
| Button, automatic style | no report |
| Button, destructive role | no report |
| Button, tint | no report |
| Button, a style of the app | no report |
| Button, bordered style | missing: Button: buttonStyle bordered |
| Button, bordered prominent style | missing: Button: buttonStyle borderedProminent |
| Button, plain style | no report |
| TextField | no report |
| SecureField | no report |
| TextEditor | no report |
| Toggle | missing: toggle |
| Slider | missing: slider |
| Stepper | no report |
| Picker | missing: Button: buttonStyle bordered |
| pickerStyle navigationLink | missing: effect contentShape |
| DatePicker | missing: datePicker |
| ProgressView | no report |
| Menu | no report |
| Link | no report |
| Divider | no report |
| Rectangle | no report |
| Circle | no report |
| RoundedRectangle | no report |
| stroke, strokeBorder | no report |
| LinearGradient | no report |
| Canvas | missing: drawing |
| VStack, HStack, ZStack | no report |
| Grid | no report |
| GeometryReader | no report |
| ForEach | no report |
| ScrollView | no report |
| LazyVStack in ScrollView | no report |
| List | no report |
| List, insetGrouped style | missing: listStyle insetGrouped |
| Section, footer | no report |
| Section, isExpanded | no report |
| Form | no report |
| NavigationStack | missing: navigationTitle |
| TabView | no report |
| frame, padding, offset | no report |
| background(Color) | no report |
| overlay | no report |
| foregroundStyle(Color) | no report |
| font, bold | no report |
| italic | no report |
| underline | missing: Text: strikethrough, underline |
| strikethrough | missing: Text: strikethrough, underline |
| lineLimit | no report |
| multilineTextAlignment | no report |
| opacity | no report |
| scaleEffect | missing: effect transform |
| rotationEffect | missing: effect transform |
| clipShape | no report |
| cornerRadius | no report |
| border | no report |
| shadow | missing: effect shadow |
| blur | missing: blur |
| mask | missing: effect mask, effect maskSource |
| disabled | no report |
| hidden | no report |
| onTapGesture | no report |
| onLongPressGesture | missing: gesture |
| gesture(DragGesture) | missing: gesture |
| allowsHitTesting | no report |
| contentShape | missing: effect contentShape |
| contextMenu | missing: contextMenu |
| onHover | missing: onHover |
| onDrag | missing: onDrag |
| dropDestination | missing: onDrop |
| onKeyPress | missing: onKeyPress |
| keyboardShortcut | missing: keyboardShortcut |
| help | missing: help |
| onOpenURL | missing: onOpenURL |
| refreshable | missing: refreshable |
| List, onMove | missing: onDrag, onDrop |
| List, swipeActions | missing: contextMenu |
| preferredColorScheme | missing: preferredColorScheme |
| sheet | missing: effect shadow |
| alert | missing: effect shadow |
| popover | missing: effect contentShape, effect shadow |
| toolbar | missing: toolbar |
| searchable | missing: searchable |
| navigationBarTitleDisplayMode | missing: navigationBarTitleDisplayMode |
| navigationBarBackButtonHidden | missing: navigationBarBackButtonHidden |
| presentationDetents | missing: presentationDetents |
| presentationDragIndicator | missing: presentationDragIndicator |
| submitLabel | missing: submitLabel |
| ignoresSafeArea | missing: ignoresSafeArea |
| scrollTargetLayout | missing: scrollTargetLayout |
| safeAreaInset | no report |
| accessibilityLabel | no report |
| accessibilityValue, accessibilityHint | no report |
| accessibilityAddTraits | no report |
| accessibilityHidden | no report |
| accessibilityElement | no report |
| accessibilityAction | no report |
| accessibilityAdjustableAction | no report |
| accessibilityCustomContent | missing: accessibilityCustomContent, accessibilityRotor |
| accessibilityInputLabels | missing: accessibilityInputLabels |
| UIKit: Color(uiColor:) | no report |
| UIKit: Image(uiImage:) | missing: image data |
| openURL | no report |
| sensoryFeedback | no report |
| UIKit: UIApplication.open, openSettingsURLString | no report |
| UIKit: UIPasteboard.string | no report |
| UIKit: UIFeedbackGenerator | no report |
| PhotosUI: PhotosPicker | no report |
| PhotosUI: photosPicker(isPresented:) | no report |
| QuickLook: quickLookPreview | no report |
| UIKit: UIViewRepresentable, shows nothing | no report |
| UIKit: UIViewRepresentable, shows something | missing: UIViewRepresentable, platformView |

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

<details><summary>Other types: 209</summary>

`AXChartDescriptorRepresentable`, `AccessibilityActionCategory`, `AccessibilityAttachmentModifier`, `AccessibilityCustomContentKey`, `AccessibilityRotorContent`, `AdaptableTabBarPlacement`, `Animatable()`, `AnimatableIgnored()`, `AnimatableValues`, `AnyGesture`, `AnyNavigationTransition`, `AnyScrollTargetBehavior`, `AnyTabContent`, `AssistiveAccess`, `AsymmetricTransition`, `AttributedTextFormatting`, `AttributedTextFormattingDefinition`, `AttributedTextValueConstraint`, `AutomaticHoverEffect`, `AutomaticNavigationTransition`, `AutomaticPresentationSizing`, `BorderedTextFieldStyle`, `ColorMatrix`, `ContentToolbarPlacement`, `ControlWidget`, `ControlWidgetConfiguration`, `ControlWidgetConfigurationBuilder`, `ControlWidgetTemplate`, `ControlWidgetTemplateBuilder`, `CrossFadeNavigationTransition`, `CustomHoverEffect`, `CustomPresentationDetent`, `DatePickerStyleConfiguration`, `DefaultToolbarItem`, `DisclosureTableRow`, `DismissBehavior`, `Document`, `DocumentBaseBox`, `DocumentConfiguration`, `DocumentCreationContext`, `DocumentCreationSource`, `DocumentGroupLaunchScene`, `DocumentLaunchGeometryProxy`, `DocumentReadConfiguration`, `DocumentReader`, `DocumentWriteConfiguration`, `DocumentWriter`, `DropConfiguration`, `DropSession`, `DynamicTableRowContent`, `EditActions`, `EditMode`, `EmptyContent`, `EmptyControlWidgetConfiguration`, `EmptyControlWidgetTemplate`, `EmptyHoverEffect`, `EmptyMatchedTransitionSourceConfiguration`, `EmptyTableRowContent`, `EmptyWidgetConfiguration`, `EnvironmentalModifier`, `ExternalNonInteractiveAccessory`, `FetchRequest`, `FetchedResults`, `FileWrapperDocumentReader`, `FileWrapperDocumentWriter`, `FillShapeStyle`, `FittedPresentationSizing`, `FixedTextVariant`, `FormPresentationSizing`, `GestureInputKinds`, `GestureStateGesture`, `GlassButtonStyle`, `GlassEffectTransition`, `GlassProminentButtonStyle`, `GridLayout`, `GroupedListStyle`, `HandGestureShortcut`, `HierarchicalShapeStyleModifier`, `HighlightHoverEffect`, `IdentityTransition`, `ImagePaint`, `IndexViewStyle`, `IndexedIdentifierCollection`, `InterfaceOrientation`, `ItemProviderTableRowModifier`, `LayoutDirectionBehavior`, `LiftHoverEffect`, `LimitedAvailabilityConfiguration`, `LinkShapeStyle`, `MatchedTransitionSourceConfiguration`, `MaterialActiveAppearance`, `MoveTransition`, `NavigationSplitViewStyleConfiguration`, `NavigationTransition`, `OffsetTransition`, `OnInsertTableRowModifier`, `OpacityTransition`, `PageIndexViewStyle`, `PagePresentationSizing`, `PageTabViewStyle`, `PaletteSelectionEffect`, `PencilDoubleTapGestureValue`, `PencilHoverPose`, `PencilPreferredAction`, `PencilSqueezeGesturePhase`, `PencilSqueezeGestureValue`, `PreferredColorSchemeKey`, `PresentationPlacement`, `PresentationSizingContext`, `PresentationSizingRoot`, `Preview(_:traits:_:body:)`, `Preview(_:traits:arguments:body:)`, `PreviewModifier`, `PushTransition`, `ReadableDocument`, `RectangleCornerInsets`, `ReorderDifference`, `ReorderableSingleCollectionIdentifier`, `RoundedRectangularShapeCorners`, `ScaleTransition`, `SceneAccessoryContent`, `ScrollContentOffsetAdjustmentBehavior`, `ScrollInputBehavior`, `ScrollInputKind`, `ScrollTarget`, `ScrollTargetBehaviorContext`, `ScrollTargetBehaviorProperties`, `ScrollTargetBehaviorPropertiesContext`, `SectionedFetchRequest`, `SectionedFetchResults`, `SelectionShapeStyle`, `Shader`, `ShaderFunction`, `ShaderLibrary`, `ShapeRole`, `SizeDependentTextVariant`, `SlideTransition`, `SliderTick`, `SliderTickBuilder`, `SliderTickContent`, `SliderTickContentForEach`, `SpacerSizing`, `SpatialEventCollection`, `SpatialEventGesture`, `State()`, `State(initialValue:)`, `State(wrappedValue:)`, `SymbolEffectTransition`, `SystemFormatStyle`, `TabBarMinimizeBehavior`, `TabBarPlacement`, `TabContent`, `TabContentBuilder`, `TabCustomizationBehavior`, `TabPlacement`, `TabSearchActivation`, `TabSectionExpansion`, `TabViewBottomAccessoryPlacement`, `TabViewCustomization`, `TableColumnAlignment`, `TableColumnContent`, `TableColumnCustomization`, `TableColumnCustomizationBehavior`, `TableForEachContent`, `TableHeaderRowContent`, `TableOutlineGroupContent`, `TableStyleConfiguration`, `TabsPickerStyle`, `TextAttribute`, `TextEditorStyleConfiguration`, `TextInputDictationActivation`, `TextInputDictationBehavior`, `TextProxy`, `TextRenderer`, `TextVariantPreference`, `TimeDataSource`, `ToolbarCustomizationBehavior`, `ToolbarCustomizationOptions`, `ToolbarItemVisibilityPriority`, `ToolbarLabelStyle`, `ToolbarMinimizationBehavior`, `ToolbarMinimizationRestoration`, `ToolbarMinimizationSafeAreaAdjustment`, `ToolbarOverflowMenu`, `ToolbarTitleMenu`, `TupleSliderTickContent`, `TupleTableColumnContent`, `TupleTableRowContent`, `UIApplicationDelegateAdaptor`, `UIGestureRecognizerRepresentable`, `UIGestureRecognizerRepresentableContext`, `UIGestureRecognizerRepresentableCoordinateSpaceConverter`, `UIHostingConfiguration`, `UIHostingController`, `UIHostingControllerSizingOptions`, `UIHostingSceneDelegate`, `UITraitBridgedEnvironmentKey`, `UIViewControllerRepresentableContext`, `UIViewRepresentableContext`, `URLDocumentConfiguration`, `WheelDatePickerStyle`, `Widget`, `WidgetBundle`, `WidgetBundleBuilder`, `WidgetConfiguration`, `WindowBackgroundShapeStyle`, `WindowManagerRole`, `WritableDocument`, `ZoomNavigationTransition`

</details>

<details><summary>Modifiers that are there, but not in every form: 34</summary>

`accessibilityActions`, `accessibilityActivationPoint`, `accessibilityDragPoint`, `accessibilityDropPoint`, `accessibilityHint`, `accessibilityInputLabels`, `accessibilityLabel`, `accessibilityRotor`, `accessibilityValue`, `allowsWindowActivationEvents`, `backgroundExtensionEffect`, `backgroundPreferenceValue`, `contextMenu`, `dragContainer`, `draggable`, `dropDestination`, `fileExporter`, `fileMover`, `gesture`, `hoverEffect`, `ignoresSafeArea`, `matchedTransitionSource`, `navigationDocument`, `onLongPressGesture`, `onOpenURL`, `onTapGesture`, `overlayPreferenceValue`, `presentationDetents`, `searchFocused`, `searchable`, `swipeActions`, `task`, `transaction`, `userActivity`

</details>

## 5. Declared, but without any effect

The engine takes these and gives the view back unchanged. A debug build shows a banner with their names, a release build logs each one once. A value that asks for what happens anyway, like `navigationBarBackButtonHidden(false)`, is not reported.

<details><summary>Modifiers, reported: 42</summary>

`accessibilityChartDescriptor`, `backgroundExtensionEffect`, `blur`, `compositingGroup`, `dragConfiguration`, `dragContainer`, `dragContainerSelection`, `drawingGroup`, `flipsForRightToLeftLayoutDirection`, `geometryGroup`, `glassEffectID`, `handlesExternalEvents`, `hoverEffect`, `ignoresSafeArea`, `indexViewStyle`, `invalidatableContent`, `matchedTransitionSource`, `menuActionDismissBehavior`, `menuOrder`, `navigationBarBackButtonHidden`, `navigationBarTitleDisplayMode`, `presentationBackgroundInteraction`, `presentationCompactAdaptation`, `presentationContentInteraction`, `presentationDetents`, `presentationDragIndicator`, `scrollEdgeEffectStyle`, `scrollTargetLayout`, `searchPresentationToolbarBehavior`, `searchSelection`, `searchToolbarBehavior`, `springLoadingBehavior`, `submitLabel`, `symbolColorRenderingMode`, `symbolVariableValueMode`, `textScale`, `textSelectionAffinity`, `toolbarRole`, `toolbarTitleDisplayMode`, `toolbarTitleMenu`, `typesettingLanguage`, `writingDirection`

</details>

These say nothing. They turn off an effect that the engine does not have, so there is nothing to report.

<details><summary>Modifiers, silent: 2</summary>

`hoverEffectDisabled`, `scrollEdgeEffectHidden`

</details>
