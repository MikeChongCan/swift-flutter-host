import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show defaultTargetPlatform, listEquals, TargetPlatform;
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import 'host.dart';
import 'live_resources.dart';
import 'platform.dart';
import 'scene.dart';
import 'services.dart';
import 'text.dart';

/// What an action of the app is for (Wire.AccessibilityAction).
enum SpokenAction { unsupported, activate, escape, named, showMenu, increment, decrement, scrollTop, scrollBottom, scrollLeading, scrollTrailing }

/// What accessibility modifiers say about a node.
class WireAccessibility {
  WireAccessibility.read(WireReader reader)
    : _flags = reader.u8(),
      label = _text(reader),
      value = _text(reader),
      hint = _text(reader),
      identifier = _text(reader),
      _added = reader.i32(),
      _removed = reader.i32(),
      headingLevel = reader.u8(),
      _children = reader.u8(),
      _isOn = reader.u8(),
      sortPriority = reader.f32(),
      actions = List.generate(reader.i32(), (_) => (SpokenAction.values[reader.u8()], reader.string()));

  static String? _text(WireReader reader) => reader.flag() ? reader.string() : null;

  final int _flags, _added, _removed, _children, _isOn;
  final String? label, value, hint, identifier;

  /// 1 to 6, 0 without one.
  final int headingLevel;
  final double sortPriority;

  /// In Swift's order: an action is performed by its place.
  final List<(SpokenAction, String)> actions;
  List<String> inputLabels = const [];
  List<(String, String, bool)> customContent = const [];

  String get spokenHint => [
    if (hint case final hint? when hint.isNotEmpty) hint,
    for (final (name, value, important) in customContent)
      if (!important) '$name, $value',
    ...inputLabels,
  ].join(', ');

  String spokenLabel(String name) => [
    if (name.isNotEmpty) name,
    for (final (label, value, important) in customContent)
      if (important) '$label, $value',
  ].join(', ');

  bool get isHidden => _flags & 1 != 0;
  bool get isDisabled => _flags & 2 != 0;
  bool get spellsOut => _flags & 4 != 0;
  bool get ignoresChildren => _children == 1;
  bool get containsChildren => _children == 2;
  bool get combinesChildren => _children == 3;

  bool get _describesGroup => _groupDetails || adds(~0);
  bool get _groupDetails => containsChildren || label != null || value != null || hint != null ||
      customContent.isNotEmpty || inputLabels.isNotEmpty || identifier != null || sortPriority != 0;
  bool get _onlySelection => adds(Trait.selected) && !adds(~Trait.selected) && !_groupDetails && actions.isEmpty;

  /// Of a switch that the app draws itself.
  bool? get isOn => _isOn == 0 ? null : _isOn == 2;

  bool adds(int trait) => _added & ~_removed & trait != 0;
  bool removes(int trait) => _removed & trait != 0;
}

/// AccessibilityTraits
abstract final class Trait {
  static const button = 1 << 0, header = 1 << 1, selected = 1 << 2, link = 1 << 3, searchField = 1 << 4, image = 1 << 5, keyboardKey = 1 << 7, modal = 1 << 14, toggle = 1 << 15;
}

/// What to tell Swift: the event, the node, and the event's number.
typedef Deed = (HostEvent, int, double);

/// The system names of symbols only describe a control if it has no
/// text or explicit label. Decide before computing spelling offsets.
class _SpokenWords {
  final parts = <(String, List<ui.TextRange>, String?)>[];
  bool _onlySymbols = true;

  String? get soleIdentifier => parts.map((part) => part.$3).nonNulls.where((id) => id.isNotEmpty).singleOrNull;

  void add(String text, List<ui.TextRange> spelling, {bool symbol = false, String? identifier}) {
    if (symbol && !_onlySymbols) return;
    if (!symbol && _onlySymbols) {
      parts.clear();
      _onlySymbols = false;
    }
    parts.add((text, spelling, identifier));
  }

  String get label => parts.map((word) => word.$1).join(', ');
}

List<ui.TextRange> _entireWord(String text) => text.isEmpty ? const [] : [ui.TextRange(start: 0, end: text.length)];

/// One stop of a screen reader, or a group of them.
class SpokenElement {
  SpokenElement(this.node, this.rect);
  final SceneNode node;
  double _order = 0;
  Offset _parentOrigin = Offset.zero;

  /// In the scene. Of a hidden one: where it would be.
  final Rect rect;

  /// It is scrolled away. A screen reader can bring it back.
  bool isScrolledAway = false;
  String label = '';
  String? _titleIdentifier;
  List<ui.TextRange> labelSpelling = const [];
  final childHints = <String>[];
  final childDetails = <WireAccessibility>[];
  final transferChildren = <SceneNode>[];

  String get spokenLabel => _said?.spokenLabel(label) ?? label;
  String get spokenHint => [if (_said?.spokenHint case final hint? when hint.isNotEmpty) hint, ...childHints].join(', ');

  /// What an activation does.
  Deed? tap;
  bool _menuOnChildren = false;
  bool _selectedByParent = false;

  /// Of a combined element: what the views in it do besides that.
  final others = <(SpokenAction, String, Deed)>[];

  /// Of a combined element: the state of the switch in it.
  bool? innerIsOn;
  List<SpokenElement> children = const [];

  WireAccessibility? get _said => node.accessibility;
  bool _is(int trait, {bool byItself = false}) => (byItself || (_said?.adds(trait) ?? false)) && !(_said?.removes(trait) ?? false);

  bool get isButton => _is(Trait.button, byItself: node.isRealButton);
  bool get isImage => _is(Trait.image, byItself: node.isPicture);
  bool get isEnabled => node.isEnabled && !(_said?.isDisabled ?? false);
  bool? get isOn => _said?.isOn ?? innerIsOn;
  bool get isKeyboardButton => tap != null && isEnabled && (isButton || isOn != null) && node.wantsFocus == null;

  /// A standalone configuration. Mounted stops reuse their annotations.
  SemanticsConfiguration configuration(SwiftHost host, double order) =>
      _configuration(host, _StableAnnotations(), order);

  SemanticsConfiguration _configuration(SwiftHost host, _StableAnnotations annotations, double order) {
    final config = SemanticsConfiguration(), said = _said;
    config
      ..isSemanticBoundary = true
      ..textDirection = host.scene.textDirection;
    final spoken = spokenLabel;
    if (spoken.isNotEmpty) config.label = spoken;
    if (spokenHint.isNotEmpty) config.hint = spokenHint;
    if (isScrolledAway) config.isHidden = true;
    if (isButton) config.isButton = true;
    if (isImage) config.isImage = true;
    if (_is(Trait.link)) config.isLink = true;
    if (_is(Trait.keyboardKey)) config.isKeyboardKey = true;
    if (_is(Trait.selected, byItself: _selectedByParent)) config.isSelected = true;
    if (_is(Trait.modal)) config.scopesRoute = true;
    if (_is(Trait.header)) {
      config.isHeader = true;
      if (said!.headingLevel > 0) config.headingLevel = said.headingLevel;
    }
    if (isButton || _is(Trait.toggle) || isOn != null) config.isEnabled = isEnabled;
    if (isOn case final isOn?) config.isToggled = isOn;
    if (node.scroll != null && node.kind == NodeKind.scroll) _scrolls(config, host);
    if (said != null) {
      if (said.value case final value?) config.value = value;
      if (said.identifier ?? _titleIdentifier case final identifier?) config.identifier = identifier;
    }
    final deeds = [...node.deeds, ...others];
    VoidCallback? run(Deed? deed) => deed == null ? null : () => host.send(deed.$1, deed.$2, deed.$3);
    VoidCallback? own(SpokenAction action) => run(deeds.where((deed) => deed.$1 == action).firstOrNull?.$3);
    if (own(SpokenAction.activate) ?? run(tap) case final activate? when isEnabled) config.onTap = activate;
    if (own(SpokenAction.escape) case final escape?) config.onDismiss = escape;
    // An otherwise empty parent with a long press would be an extra unnamed
    // Android accessibility target alongside the buttons offering that menu.
    if (own(SpokenAction.showMenu) case final showMenu? when !_menuOnChildren || spoken.isNotEmpty) {
      config.onLongPress = showMenu;
    }
    if (own(SpokenAction.increment) case final increment?) {
      config.onIncrease = increment;
      // Flutter wants the value after the step too. Only the app knows it, and it says so when the step is done.
      if (config.value.isNotEmpty) config.increasedValue = config.value;
    }
    if (own(SpokenAction.decrement) case final decrement?) {
      config.onDecrease = decrement;
      if (config.value.isNotEmpty) config.decreasedValue = config.value;
    }
    // Flutter's Android bridge joins value, label and hint in that order.
    // Keep a named button's current choice after its name. Adjustable controls
    // need their separate value for increase and decrease actions.
    if (defaultTargetPlatform == TargetPlatform.android && isButton && isOn == null && !_is(Trait.toggle) &&
        (said?.label ?? '').isNotEmpty && config.value.isNotEmpty && config.onIncrease == null && config.onDecrease == null) {
      config.label = '$spoken, ${config.value}';
      config.value = '';
    }
    // Flutter's names say where the content goes, SwiftUI's which end comes nearer.
    if (own(SpokenAction.scrollBottom) case final scroll?) config.onScrollUp = scroll;
    if (own(SpokenAction.scrollTop) case final scroll?) config.onScrollDown = scroll;
    if (own(SpokenAction.scrollTrailing) case final scroll?) config.onScrollLeft = scroll;
    if (own(SpokenAction.scrollLeading) case final scroll?) config.onScrollRight = scroll;
    final named = <CustomSemanticsAction, VoidCallback>{};
    for (final (kind, name, deed) in deeds) {
      if (kind != SpokenAction.named || name.isEmpty) continue;
      // Flutter knows them by their names: the second "Delete" would replace the first.
      var action = CustomSemanticsAction(label: name);
      for (var count = 2; named.containsKey(action); count++) {
        action = CustomSemanticsAction(label: '$name $count');
      }
      named[action] = run(deed)!;
    }
    for (final details in [if (said != null) said, ...childDetails]) {
      // Give voice and switch users named actions. Preserve explicit actions
      // when an app uses the same name for more than one purpose.
      if (config.onTap case final activate? when isEnabled) {
        for (final label in details.inputLabels) {
          if (label.trim().isNotEmpty && label != spoken) {
            named.putIfAbsent(CustomSemanticsAction(label: label), () => activate);
          }
        }
      }
      for (final (label, value, _) in details.customContent) {
        final message = [label, value].where((part) => part.trim().isNotEmpty).join(', ');
        if (message.isNotEmpty) {
          named.putIfAbsent(CustomSemanticsAction(label: message), () => () => AnnouncementRequest(message).perform(host));
        }
      }
    }
    if (node.scroll case final scroll? when scroll.canRefresh && !scroll.isRefreshing && isEnabled) {
      named[const CustomSemanticsAction(label: 'Refresh')] = () => host.releaseScroll(node, -60);
    }
    if (isEnabled) {
      addSpokenTransferActions(host, node, named);
      for (final child in transferChildren) {
        addSpokenTransferActions(host, child, named);
      }
    }
    if (named.isNotEmpty) config.customSemanticsActions = named;
    annotations._prepare(config, this, order);
    return config;
  }

  void _scrolls(SemanticsConfiguration config, SwiftHost host) {
    final scroll = node.scroll!, size = node.frame.size, offset = node.scrollOffset;
    final right = math.max(0.0, scroll.extent.width - size.width), bottom = math.max(0.0, scroll.extent.height - size.height);
    // Flutter's node has one position. The vertical one is what a reader asks for.
    config
      ..hasImplicitScrolling = true
      ..scrollExtentMin = 0
      ..scrollExtentMax = scroll.isVertical ? bottom : right
      ..scrollPosition = (scroll.isVertical ? offset.dy : offset.dx).clamp(0, scroll.isVertical ? bottom : right).toDouble();
    if (!scroll.isEnabled) return;
    // A little of the page before stays, as with Flutter's own scroll views.
    void by(Axis axis, double pages) {
      if (host.scene.isCoveredByModal(node)) return;
      final vertical = axis == Axis.vertical;
      final target = vertical ? offset.dy + pages * size.height : offset.dx + pages * size.width;
      if (scroll.snaps) {
        host.releaseScroll(node, vertical ? -61 : -62, target);
      } else {
        node.movers[axis]?.call(target);
      }
    }
    if (scroll.isVertical && offset.dy < bottom) config.onScrollUp = () => by(Axis.vertical, 0.8);
    if (scroll.isVertical && offset.dy > 0) config.onScrollDown = () => by(Axis.vertical, -0.8);
    if (scroll.isHorizontal && offset.dx < right) config.onScrollLeft = () => by(Axis.horizontal, 0.8);
    if (scroll.isHorizontal && offset.dx > 0) config.onScrollRight = () => by(Axis.horizontal, -0.8);
  }
}

extension on SceneNode {
  bool get isPicture => kind == NodeKind.image || kind == NodeKind.symbol || (kind == NodeKind.unsupported && pictureName.isNotEmpty);

  /// Not an area that the app listens to for taps.
  bool get isRealButton => kind == NodeKind.button && (dimsWhenHeld || hearsPress);

  Deed get _tap => (HostEvent.primary, id, 0);

  /// The app's own actions.
  List<(SpokenAction, String, Deed)> get deeds => [
    for (final (index, (kind, name)) in (accessibility?.actions ?? const <(SpokenAction, String)>[]).indexed)
      (kind, name, (HostEvent.accessibilityAction, id, index.toDouble())),
  ];
  bool get _isSilent => isMaskSource || totalOpacity <= 0 || (accessibility?.isHidden ?? false);
  bool get _unnamedPicture => isPicture && ownName!.isEmpty && accessibility?.customContent.isNotEmpty != true &&
      accessibility?.inputLabels.isNotEmpty != true && !hasSpokenTransferPoint;

  /// What it is called without its children. Null: it says nothing by itself.
  String? get ownName {
    final given = accessibility?.label;
    if (given != null && given.isNotEmpty) return given;
    return switch (kind) {
      NodeKind.text => text!.isRedacted ? null : text!.string,
      NodeKind.textField => field!.placeholder,
      _ => isPicture ? pictureName : null,
    };
  }

  List<ui.TextRange> _spelling(String word) {
    if (accessibility?.spellsOut == true) return _entireWord(word);
    return word == text?.string ? spelledRanges : const [];
  }

  /// It is one stop with all that is in it.
  bool get isOneStop {
    final said = accessibility;
    if (isRealButton || kind == NodeKind.text || isPicture) return true;
    if (said == null || said.containsChildren || kind == NodeKind.scroll) return false;
    // A named area with a tap: the tap belongs to the name.
    if (kind == NodeKind.button && (said.label != null || said.value != null || said.hint != null)) return true;
    return hasSpokenTransferPoint || said.ignoresChildren ||
        said.combinesChildren ||
        said.isOn != null ||
        said.adds(Trait.button) ||
        (gesture?.touchFlags == null && said.actions.any((action) => action.$1 == SpokenAction.activate));
  }

  /// It says something about its children as a group.
  bool get isGroup {
    final said = accessibility;
    return kind == NodeKind.scroll || (said != null && (hasSpokenTransferPoint || said._describesGroup || said.actions.isNotEmpty));
  }

  bool get sharesRowActions {
    final row = gesture;
    if (row == null || !(row.hasMenu || row.canMove || row.canSwipe(1) || row.canSwipe(-1))) return false;
    return !hasSpokenTransferPoint && accessibility?._describesGroup == false;
  }

  bool get hasSpokenTransferPoint => spokenDragPoint != null || spokenDropPoint != null;
}

/// Include clipped and off-screen stops. Moving them may bring them into
/// view even though a reader cannot reach them at their current position.
bool canMoveSpokenElement(SceneNode node) {
  if (node._isSilent || node._unnamedPicture) return false;
  return node.kind == NodeKind.textField || node.isOneStop || node.isGroup || node.gesture?.hasMenu == true ||
      node.hasSpokenTransferPoint || node.children.any(canMoveSpokenElement);
}

/// What a screen reader finds in a scene, in its order: that of the views in Swift, unless the app gives priorities.
List<SpokenElement> spokenElements(Scene scene) {
  final elements = _Reader().read(scene.root);
  var order = 0.0;
  void number(List<SpokenElement> siblings, Offset parentOrigin) {
    for (final element in siblings) {
      element._order = order++;
      element._parentOrigin = parentOrigin;
      if (element.children.isNotEmpty) number(element.children, isWindowsHost ? element.rect.topLeft : Offset.zero);
    }
  }
  number(elements, Offset.zero);
  return elements;
}

/// A modal hides what is behind it. Later layers, including a sheet that
/// allows interaction with its presenter, share the same scope.
List<SceneNode> modalScope(SceneNode root) {
  List<SceneNode>? find(SceneNode node) {
    if (node._isSilent) return null;
    for (var index = node.children.length - 1; index >= 0; index--) {
      final scope = find(node.children[index]);
      if (scope != null) return scope..addAll(node.children.skip(index + 1));
    }
    return node.accessibility?.adds(Trait.modal) == true ? [node] : null;
  }
  return find(root) ?? [root];
}

class _Surroundings {
  const _Surroundings({required this.matrix, this.clip, this.cut, this.isInScroll = false, this.tap, this.takesTouches = true});
  final Matrix4 matrix;

  /// What all clips leave, and what those leave that no scrolling moves away: the ones inside the innermost scroll view.
  final Rect? clip, cut;
  final bool isInScroll, takesTouches;
  final Deed? tap;
}

class _Reader {
  /// Preserve the button's own role, value, identifier and activation. A name
  /// placed on the menu itself can name one button, but not several siblings.
  bool _preserveMenuButtons(SceneNode parent) {
    final named = parent.accessibility?.label != null || parent.accessibility?.value != null;
    var count = 0;
    bool visit(SceneNode node) {
      if (node._isSilent) return false;
      if (node.isRealButton) return !named || ++count > 1;
      return !node.isOneStop && node.children.any(visit);
    }
    return parent.children.any(visit);
  }

  List<SpokenElement> read(SceneNode root) {
    final result = <SpokenElement>[];
    for (final start in modalScope(root)) {
      _visit(start, _Surroundings(matrix: start.parent?.childrenToScene ?? Matrix4.identity(), clip: start.visibleArea?.getBounds()), result);
    }
    return _sorted(result);
  }

  void _visit(SceneNode node, _Surroundings around, List<SpokenElement> result) {
    if (node._isSilent) return;
    // A picture without a name is decoration.
    if (node._unnamedPicture) return;
    final matrix = around.matrix.multiplied(node.toParent), bounds = MatrixUtils.transformRect(matrix, Offset.zero & node.frame.size);
    final takesTouches = around.takesTouches && node.kind != NodeKind.untouchable;
    final tap = !takesTouches ? null : node.kind == NodeKind.button ? (node.takesTap ? node._tap : null) : around.tap;

    SpokenElement? element() {
      // A child can still have finite bounds inside a larger projected frame.
      if (!node.hasFiniteBounds(bounds)) return null;
      final cut = around.cut?.intersect(bounds);
      if (cut != null && (cut.width <= 0 || cut.height <= 0)) return null;
      final clip = around.clip, seen = clip == null ? bounds : bounds.intersect(clip), isSeen = seen.width > 0 && seen.height > 0;
      if (!isSeen && !around.isInScroll) return null;
      return SpokenElement(node, isSeen ? seen : bounds)
        ..isScrolledAway = !isSeen
        ..tap = tap;
    }

    if (node.kind == NodeKind.textField) {
      // Its own widget says the rest.
      if (element() case final field?) result.add(field..label = node.ownName!);
      return;
    }
    // A context menu can surround a label, one button or a row of buttons.
    // Only an explicit combine should turn sibling buttons into named actions.
    final automaticMenu = node.gesture?.hasMenu == true && node.accessibility?._children == 0;
    final menuLabel = automaticMenu && !_preserveMenuButtons(node);
    if (node.isOneStop || menuLabel) {
      final stop = element();
      if (stop == null) return;
      final said = node.accessibility, others = <SceneNode>[];
      final combines = menuLabel || said?.combinesChildren == true;
      if (said?.ignoresChildren ?? false) {
        stop.label = node.ownName ?? '';
      } else {
        var words = _SpokenWords();
        final details = <String>[];
        for (final child in node.children) {
          _collect(child, words, others, withControls: combines, details: details, hints: stop.childHints,
              actions: stop.childDetails, transferNodes: stop.transferChildren);
        }
        final own = node.ownName;
        // Only the merged title can name a disclosure heading. A button in
        // the title can still supply a fallback label, never its identifier.
        final heading = combines && node.isRealButton && said?.adds(Trait.header) == true;
        if (heading) {
          var title = words;
          if (others.isNotEmpty) {
            title = _SpokenWords();
            for (final child in node.children) {
              _collect(child, title, null, withControls: false);
            }
            if (title.parts.isNotEmpty) words = title;
            // A named action has no identifier slot. Identified buttons
            // remain separate targets with their own bounds and activation.
            bool separate(SceneNode other) => other.isRealButton && other.accessibility?.identifier?.isNotEmpty == true;
            stop.children = _sorted([for (final other in others.where(separate)) ..._elements(other, around, takesTouches)]);
            others.removeWhere(separate);
          }
          if (said?.identifier == null) stop._titleIdentifier = title.soleIdentifier;
        }
        final name = own ?? words.label;
        stop.label = [if (name.isNotEmpty) name, ...details].join(', ');
        if (own != null) {
          stop.labelSpelling = node._spelling(own);
        } else {
          var offset = 0;
          final ranges = <ui.TextRange>[];
          for (final (part, spelling, _) in words.parts) {
            for (final range in spelling) {
              ranges.add(ui.TextRange(start: offset + range.start, end: offset + range.end));
            }
            offset += part.length + 2;
          }
          stop.labelSpelling = ranges;
        }
        if (combines) {
          _combine(stop, others, takesTouches);
        } else {
          // Other controls in a button stay stops of their own.
          stop.children = _sorted([for (final other in others) ..._elements(other, around, takesTouches)]);
        }
      }
      if (_saysSomething(stop)) result.add(stop);
      return;
    }

    final cut = node.childClipBounds;
    final inner = cut == null ? null : MatrixUtils.transformRect(matrix, cut);
    if (inner != null && !node.hasFiniteBounds(inner)) return;
    final surroundings = _Surroundings(
      matrix: matrix.multiplied(Matrix4.translationValues(-node.scrollOffset.dx, -node.scrollOffset.dy, 0)),
      clip: inner == null ? around.clip : around.clip?.intersect(inner) ?? inner,
      cut: node.kind == NodeKind.scroll ? null : inner == null ? around.cut : around.cut?.intersect(inner) ?? inner,
      isInScroll: around.isInScroll || node.kind == NodeKind.scroll,
      tap: tap,
      takesTouches: takesTouches,
    );
    final isGroup = node.isGroup, children = isGroup ? <SpokenElement>[] : result;
    for (final child in node.children) {
      _visit(child, surroundings, children);
    }
    if (!isGroup) return;
    // Menus and swipe actions belong to the existing stops in a row.
    // Keep each control's identity, bounds and primary action. A child
    // menu takes precedence over a surrounding one.
    if (node.sharesRowActions && children.isNotEmpty && children.every((child) => child.node.isOneStop)) {
      final actions = node.deeds;
      for (final child in children) {
        if (child.isEnabled) child.others.addAll(actions);
      }
      result.addAll(children);
      return;
    }
    final group = element();
    if (group == null) return;
    // An otherwise unnamed selection target belongs to the label that
    // activates it or to the automatic button occupying the whole cell.
    // Keep the label's identifier and leave embedded controls independent.
    if (node.kind == NodeKind.button && tap != null && node.accessibility?._onlySelection == true) {
      final owner = children.where((child) =>
          child.tap == tap || (child.node.hearsPress && child.rect == group.rect)).firstOrNull;
      if (owner != null) {
        owner._selectedByParent = true;
        result.addAll(children);
        return;
      }
    }
    if (automaticMenu) {
      // A reader on any enabled button can still invoke the surrounding menu.
      final menu = node.deeds.where((deed) => deed.$1 == SpokenAction.showMenu).firstOrNull;
      void offer(SpokenElement child) {
        if (menu != null && child.isButton && child.isEnabled &&
            !child.node.deeds.any((deed) => deed.$1 == SpokenAction.showMenu)) {
          child.others.add(menu);
          group._menuOnChildren = true;
        }
        for (final nested in child.children) {
          offer(nested);
        }
      }
      for (final child in children) {
        offer(child);
      }
    }
    // A gesture on one label keeps its actions on that label. A form or
    // another control retains its own stops and the gesture surrounds it.
    if ((node.gesture?.touchFlags != null || node.gesture?.hasMenu == true) &&
        node.accessibility?.containsChildren != true && children.length == 1 &&
        children.single.node.kind == NodeKind.text && children.single.node.accessibility == null) {
      group.label = node.ownName ?? children.single.label;
      group.labelSpelling = node.ownName == null ? children.single.labelSpelling : node._spelling(group.label);
      result.add(group);
      return;
    }
    result.add(
      group
        ..label = node.accessibility?.label ?? ''
        // Its children have it.
        ..tap = null
        ..children = _sorted(children),
    );
  }

  /// The first thing in it that can be activated is what the whole does, the others are its actions, as on iOS.
  void _combine(SpokenElement stop, List<SceneNode> controls, bool takesTouches) {
    var hasTap = stop.node.kind == NodeKind.button || stop.node.deeds.any((deed) => deed.$1 == SpokenAction.activate);
    for (final control in controls) {
      final deeds = control.deeds, activation = deeds.where((deed) => deed.$1 == SpokenAction.activate).firstOrNull?.$3;
      final tap = activation ?? (takesTouches && control.takesTap ? control._tap : null);
      if (tap != null && !hasTap) {
        hasTap = true;
        stop
          ..tap = tap
          ..innerIsOn = control.accessibility?.isOn;
      } else if (tap != null) {
        final words = _SpokenWords();
        _collect(control, words, null, withControls: true);
        stop.others.add((SpokenAction.named, words.label, tap));
      }
      stop.others.addAll(deeds.where((deed) => deed.$1 != SpokenAction.activate));
    }
  }

  /// Elements of a control somewhere in another one.
  List<SpokenElement> _elements(SceneNode node, _Surroundings around, bool takesTouches) {
    final result = <SpokenElement>[];
    _visit(
      node,
      _Surroundings(matrix: node.parent!.childrenToScene, clip: around.clip, cut: around.cut, isInScroll: around.isInScroll, takesTouches: takesTouches),
      result,
    );
    return result;
  }

  static bool _saysSomething(SpokenElement element) {
    final said = element.node.accessibility;
    return element.spokenLabel.trim().isNotEmpty || element.spokenHint.isNotEmpty || element.children.isNotEmpty ||
        element.tap != null || element.node.hasSpokenTransferPoint || element.transferChildren.isNotEmpty ||
        (said?.value ?? '').isNotEmpty || (said?.actions.isNotEmpty ?? false);
  }

  /// The words in a node. Controls go to `controls`; their words count only if asked for.
  void _collect(SceneNode node, _SpokenWords words, List<SceneNode>? controls, {
    required bool withControls,
    List<String>? details,
    List<String>? hints,
    List<WireAccessibility>? actions,
    List<SceneNode>? transferNodes,
  }) {
    if (node._isSilent) return;
    if (withControls) {
      if (node.kind == NodeKind.button || node.deeds.isNotEmpty) controls?.add(node);
      // What is in a button belongs to it.
      if (node.isOneStop) controls = null;
    } else if (node.isRealButton || node.kind == NodeKind.textField || node.kind == NodeKind.scroll) {
      controls?.add(node);
      return;
    }
    final own = node.ownName, value = node.accessibility?.value;
    if (own != null) {
      if (own.trim().isNotEmpty) {
        final implicitSymbol = node.kind == NodeKind.symbol && (node.accessibility?.label ?? '').isEmpty;
        words.add(own, node._spelling(own), symbol: implicitSymbol, identifier: node.accessibility?.identifier);
      }
    } else if (!(node.accessibility?.ignoresChildren ?? false)) {
      for (final child in node.children) {
        _collect(child, words, controls, withControls: withControls, details: details, hints: hints, actions: actions,
            transferNodes: transferNodes);
      }
    }
    if (value != null && value.isNotEmpty) words.add(value, node.accessibility?.spellsOut == true ? _entireWord(value) : const []);
    if (node.hasSpokenTransferPoint) transferNodes?.add(node);
    if (node.accessibility case final said?) {
      if (said.inputLabels.isNotEmpty || said.customContent.isNotEmpty) actions?.add(said);
      final detail = said.spokenLabel('');
      if (detail.isNotEmpty) details?.add(detail);
      if (said.spokenHint.isNotEmpty) hints?.add(said.spokenHint);
    }
  }

  static List<SpokenElement> _sorted(List<SpokenElement> elements) {
    if (elements.every((element) => element.node.accessibility == null || element.node.accessibility!.sortPriority == 0)) return elements;
    double priority(SpokenElement element) => element.node.accessibility?.sortPriority ?? 0;
    // Dart's sort does not keep the order of equals.
    final places = {for (final (place, element) in elements.indexed) element: place};
    return elements..sort((a, b) => priority(a) == priority(b) ? places[a]!.compareTo(places[b]!) : priority(b).compareTo(priority(a)));
  }
}

/// Flutter compares sort keys, spelling attributes and custom callbacks by identity. Reuse them
/// while their meaning to a reader is unchanged so updateWith can compare
/// the actual annotations, bounds and children. Keep this state only for
/// stops still in the tree, including the editor's own semantics boundary.
mixin class _StableAnnotations {
  OrdinalSortKey? _key;
  String? _identifier;
  Map<ui.TextRange, ui.SpellOutStringAttribute>? _spelling;
  Map<CustomSemanticsAction, VoidCallback> _targets = const {}, _dispatch = const {};

  void _prepare(SemanticsConfiguration config, SpokenElement stop, double order) {
    // Flutter does not compare identifier on its own. A changed identifier
    // needs a fresh key too, without replacing the focused SemanticsNode.
    if (_key?.order != order || _identifier != config.identifier) {
      _key = OrdinalSortKey(order);
      _identifier = config.identifier;
    }
    config.sortKey = _key;
    final spellsOut = stop._said?.spellsOut == true;
    if (spellsOut || stop.labelSpelling.isNotEmpty) {
      final previous = _spelling;
      final current = _spelling = <ui.TextRange, ui.SpellOutStringAttribute>{};
      AttributedString spell(String text, List<ui.TextRange> ranges) => AttributedString(text, attributes: [
        for (final range in ranges)
          if (range.start >= 0 && range.end > range.start && range.end <= text.length)
            current.putIfAbsent(range, () => previous?[range] ?? ui.SpellOutStringAttribute(range: range)),
      ]);
      final ranges = spellsOut ? _entireWord(config.label) : stop.labelSpelling;
      if (ranges.isNotEmpty) config.attributedLabel = spell(config.label, ranges);
      if (spellsOut && config.hint.isNotEmpty) config.attributedHint = spell(config.hint, _entireWord(config.hint));
      if (spellsOut && config.value.isNotEmpty) config.attributedValue = spell(config.value, _entireWord(config.value));
    } else {
      _spelling = null;
    }
    final actions = config.customSemanticsActions;
    if (actions.isEmpty) {
      _targets = _dispatch = const {};
      return;
    }
    // A new handler for the same action must take effect immediately.
    // A different order of actions must also reach the platform.
    _targets = actions;
    if (!listEquals(actions.keys.toList(), _dispatch.keys.toList())) {
      _dispatch = {for (final action in actions.keys) action: () => _targets[action]?.call()};
    }
    config.customSemanticsActions = _dispatch;
  }
}

/// Marks the semantics that a text field's own widgets make, so they get their place among the painted elements.
class _FieldTag extends SemanticsTag {
  const _FieldTag(this.node) : super('SwiftTextField');
  final int node;

  @override
  bool operator ==(Object other) => other is _FieldTag && other.node == node;
  @override
  int get hashCode => node.hashCode;
}

/// A widget rebuild can be for paint alone. Flutter still reports its own
/// child changes, including focus, text edits and layout, independently.
abstract class _RenderReader extends RenderProxyBox {
  _RenderReader(this.host) : _revision = host.scene.spokenRevision;
  final SwiftHost host;
  int _revision;

  void updateScene() {
    if (_revision == host.scene.spokenRevision) return;
    _revision = host.scene.spokenRevision;
    markNeedsSemanticsUpdate();
  }
}

/// Around the widget of a text field. What a screen reader does not find is left out.
class FieldSemantics extends SingleChildRenderObjectWidget {
  const FieldSemantics(this.host, this.node, {super.key, required super.child});
  final SwiftHost host;
  final SceneNode node;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderFieldSemantics(host, node);

  @override
  void updateRenderObject(BuildContext context, _RenderFieldSemantics renderObject) => renderObject.updateScene();
}

class _RenderFieldSemantics extends _RenderReader {
  _RenderFieldSemantics(super.host, this.node);
  final SceneNode node;

  @override
  void describeSemanticsConfiguration(SemanticsConfiguration config) {
    super.describeSemanticsConfiguration(config);
    config.addTagForChildren(_FieldTag(node.id));
  }

  @override
  void visitChildrenForSemantics(RenderObjectVisitor visitor) {
    if (host.scene.spokenFields.containsKey(node.id)) super.visitChildrenForSemantics(visitor);
  }

  /// A reader asks for it, and Flutter when the caret has gone out of sight.
  @override
  void showOnScreen({RenderObject? descendant, Rect? rect, Duration duration = Duration.zero, Curve curve = Curves.ease}) {
    node.reveal();
    super.showOnScreen(descendant: descendant, rect: rect, duration: duration, curve: curve);
  }
}

/// Makes one stop of the widgets of a text field, with the name that Swift gives it.
class FieldStop extends SingleChildRenderObjectWidget {
  const FieldStop(this.host, this.node, {super.key, required super.child});
  final SwiftHost host;
  final SceneNode node;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderFieldStop(host, node);

  @override
  void updateRenderObject(BuildContext context, _RenderFieldStop renderObject) => renderObject.updateScene();
}

class _RenderFieldStop extends _RenderReader with _StableAnnotations {
  _RenderFieldStop(super.host, this.node);
  final SceneNode node;

  @override
  void assembleSemanticsNode(SemanticsNode field, SemanticsConfiguration config, Iterable<SemanticsNode> children) {
    // A focus update can reuse the previous semantics transform. Always
    // derive the editor's position from paint, keeping Flutter's local clip.
    if (isWindowsHost) {
      final origin = host.scene.spokenFields[node.id]?._parentOrigin;
      if (origin != null) {
        RenderObject? scene = parent;
        while (scene != null && scene is! _RenderSceneSemantics) {
          scene = scene.parent;
        }
        if (scene != null) {
          field.transform = Matrix4.translationValues(-origin.dx, -origin.dy, 0)..multiply(getTransformTo(scene));
        }
      }
    }
    super.assembleSemanticsNode(field, config, children);
  }

  @override
  void describeSemanticsConfiguration(SemanticsConfiguration config) {
    super.describeSemanticsConfiguration(config);
    final said = node.accessibility, stop = host.scene.spokenFields[node.id];
    config
      ..isSemanticBoundary = true
      ..isMergingSemanticsOfDescendants = true
      ..textDirection = host.scene.textDirection
      ..isEnabled = node.field?.isEnabled ?? true;
    final label = said?.spokenLabel(stop?.label ?? '') ?? stop?.label ?? '';
    if (label.isNotEmpty) config.label = label;
    if (stop?.isScrolledAway ?? false) config.isHidden = true;
    if (said?.spokenHint case final hint? when hint.isNotEmpty) config.hint = hint;
    if (said?.identifier case final identifier?) config.identifier = identifier;
    if (node.hasSpokenTransferPoint && (node.field?.isEnabled ?? true)) {
      final actions = <CustomSemanticsAction, VoidCallback>{};
      addSpokenTransferActions(host, node, actions);
      if (actions.isNotEmpty) config.customSemanticsActions = actions;
    }
    if (stop != null) _prepare(config, stop, stop._order);
  }
}

/// Gives screen readers the scene. The child has the painted scene, which says nothing by itself, and the text fields, which do.
class SceneSemantics extends SingleChildRenderObjectWidget {
  const SceneSemantics(this.host, {super.key, required super.child, this.keyboard = false, this.focusedButton});
  final SwiftHost host;
  final bool keyboard;
  final SceneNode? focusedButton;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderSceneSemantics(host, keyboard, focusedButton);

  /// The host has told its listeners of a change.
  @override
  void updateRenderObject(BuildContext context, _RenderSceneSemantics renderObject) => renderObject
    ..focusedButton = focusedButton
    ..updateScene();
}

class _SceneStop extends SemanticsNode with _StableAnnotations {
  _SceneStop({required super.showOnScreen});
}

typedef _NativeStop = (SemanticsNode child, int? field, SemanticsNode? parent);

class _RenderSceneSemantics extends _RenderReader {
  _RenderSceneSemantics(super.host, this.keyboard, this._focusedButton);
  final bool keyboard;

  /// By Swift's number of the node, so a reader stays where it is when something changes.
  Map<int, _SceneStop> _nodes = {};
  SemanticsNode? _root;
  int? _assembledRevision;
  List<_NativeStop> _native = const [];
  List<SemanticsNode> _assembled = const [];
  SceneNode? _focusedButton;

  set focusedButton(SceneNode? button) {
    if (button == _focusedButton) return;
    _focusedButton = button;
    _assembledRevision = null;
    markNeedsSemanticsUpdate();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    host.scene.renderResourceReaders.add(_readResources);
  }

  @override
  void detach() {
    host.scene.renderResourceReaders.remove(_readResources);
    _forgetAssembly();
    super.detach();
  }

  void _forgetAssembly() {
    _assembledRevision = null;
    _native = const [];
    _assembled = const [];
  }

  void _readResources(LiveResources live) {
    if (_root case final root?) live.addSemanticsTree(root);
  }

  @override
  void describeSemanticsConfiguration(SemanticsConfiguration config) {
    super.describeSemanticsConfiguration(config);
    config
      ..isSemanticBoundary = true
      ..explicitChildNodes = true;
  }

  @override
  void assembleSemanticsNode(SemanticsNode node, SemanticsConfiguration config, Iterable<SemanticsNode> children) {
    // A Flutter scrollable can request assembly even on a paint-only frame.
    // Native editors update their own nodes (including selection and focus).
    // Reuse the Swift stops as long as the same editors are in the same groups.
    final revision = host.scene.spokenRevision;
    final native = [
      for (final child in children) (child, child.tags?.whereType<_FieldTag>().firstOrNull?.node, child.parent),
    ];
    if (_assembledRevision == revision && identical(_root, node) && listEquals(_native, native)) {
      node.updateWith(config: config, childrenInInversePaintOrder: _assembled);
      return;
    }
    final fields = <int, SemanticsNode>{}, others = <SemanticsNode>[], used = <int, _SceneStop>{};
    for (final (child, field, _) in native) {
      field == null ? others.add(child) : fields[field] = child;
    }
    SemanticsNode? make(SpokenElement element) {
      final id = element.node.id;
      if (element.node.kind == NodeKind.textField) return fields[id];
      final result = used[id] = _nodes[id] ?? _SceneStop(showOnScreen: () => host.scene.nodes[id]?.reveal());
      // Windows AX adds every parent's rect origin as well as its transform.
      // Place each stop by transform alone, in its parent's coordinates.
      if (isWindowsHost) {
        final offset = element.rect.topLeft - element._parentOrigin;
        result.rect = Offset.zero & element.rect.size;
        result.transform = Matrix4.translationValues(offset.dx, offset.dy, 0);
      } else {
        result.rect = element.rect;
      }
      final inner = element.children.map(make).nonNulls.toList();
      final annotations = element._configuration(host, result, element._order);
      if (isWindowsHost && keyboard && element.isKeyboardButton) {
        annotations.isFocused = element.node == _focusedButton;
      }
      result.updateWith(config: annotations, childrenInInversePaintOrder: inner);
      return result;
    }

    final elements = host.scene.spoken.map(make).nonNulls.toList();
    _nodes = used;
    _assembled = [...elements, ...others];
    node.updateWith(config: config, childrenInInversePaintOrder: _assembled);
    _assembledRevision = revision;
    _native = [for (final (child, field, _) in native) (child, field, child.parent)];
    _root = node;
  }

  @override
  void clearSemantics() {
    super.clearSemantics();
    _forgetAssembly();
    _nodes = {};
    _root = null;
  }
}

void addSpokenTransferActions(SwiftHost host, SceneNode node, Map<CustomSemanticsAction, VoidCallback> actions) {
  final scene = host.scene;
  final source = scene.spokenDragSource;
  if (!scene.canFocus(node)) return;

  void add((Offset, String)? point, {required bool pick}) {
    if (point == null) return;
    final (unit, description) = point;
    Offset anchor() {
      final size = node.frame.size;
      return MatrixUtils.transformPoint(node.toScene, Offset(unit.dx * size.width, unit.dy * size.height));
    }
    final position = anchor();
    if (!position.isFinite) return;
    final destination = scene.transferAt(position, source: pick);
    if (destination == null) return;
    final operation = pick ? 'Drag' : 'Drop';
    final label = description.isEmpty ? operation : '$operation $description';
    actions.putIfAbsent(CustomSemanticsAction(label: label), () => () {
      final position = anchor();
      if (!position.isFinite) return;
      if (!scene.canFocus(node) || !identical(scene.transferAt(position, source: pick), destination)) return;
      if (pick) {
        host.transfers.begin(destination, position, spoken: true);
      } else if (source != null && scene.spokenDragSource == source) {
        host.transfers.end(position, cancelled: false);
      }
    });
  }

  if (source == null) {
    add(node.spokenDragPoint, pick: true);
  } else {
    add(node.spokenDropPoint, pick: false);
    if (node.spokenDragPoint != null || node.spokenDropPoint != null) {
      actions.putIfAbsent(const CustomSemanticsAction(label: 'Cancel drag'), () => () {
        if (scene.spokenDragSource == source) host.transfers.end(Offset.zero, cancelled: true);
      });
    }
  }
}
