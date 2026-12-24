import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

import 'host.dart';
import 'scene.dart';

/// Shows the host's scene. Minimal host for gate 0: text fields lie on top of the painted nodes. The one host widget with the scene's
/// z-order (plan, rule 29) replaces it at gate 2.
class SwiftView extends StatelessWidget {
  const SwiftView(this.host, {super.key});
  final SwiftHost host;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: host,
    builder: (context, _) => Stack(
      children: [
        Positioned.fill(
          child: RawGestureDetector(
            behavior: HitTestBehavior.opaque,
            gestures: {
              TapGestureRecognizer: GestureRecognizerFactoryWithHandlers<TapGestureRecognizer>(
                TapGestureRecognizer.new,
                (tap) => tap.onTapUp = (details) {
                  final button = host.scene.buttonAt(details.localPosition);
                  if (button != null) host.send(HostEvent.primary, button.id);
                },
              ),
            },
            child: CustomPaint(painter: _ScenePainter(host)),
          ),
        ),
        for (final node in host.scene.fields)
          Positioned.fromRect(
            key: ValueKey(node.id),
            rect: node.position & node.frame.size,
            child: SwiftTextField(host, node, node.field!),
          ),
      ],
    ),
  );
}

class _ScenePainter extends CustomPainter {
  _ScenePainter(this.host) : super(repaint: host);
  final SwiftHost host;

  @override
  void paint(Canvas canvas, Size size) => host.scene.paint(canvas);

  @override
  bool shouldRepaint(_ScenePainter old) => old.host != host;
}

/// Flutter's own text field, whose text belongs to Swift's binding (plan, rules 19 to 21).
class SwiftTextField extends StatefulWidget {
  const SwiftTextField(this.host, this.node, this.content, {super.key});
  final SwiftHost host;
  final SceneNode node;
  final FieldContent content;

  @override
  State<SwiftTextField> createState() => SwiftTextFieldState();
}

class SwiftTextFieldState extends State<SwiftTextField> {
  late final controller = TextEditingController(text: widget.content.text);
  late final focus = FocusNode();
  late TextEditingValue _known = controller.value;
  bool _isWriting = false;

  /// How often Swift ended a composition with a value of the app. A transform never does.
  int endedCompositions = 0;

  int get _id => widget.node.id;

  @override
  void initState() {
    super.initState();
    widget.host.fieldWriters[_id] = _write;
    controller.addListener(_edited);
    focus.addListener(_focusChanged);
    if (widget.content.wantsFocus) focus.requestFocus();
  }

  @override
  void didUpdateWidget(SwiftTextField old) {
    super.didUpdateWidget(old);
    if (identical(old.content, widget.content)) return;
    final content = widget.content;
    if (content.carriesText) _write(content.text, content.selectionStart, content.selectionEnd, fromApp: true);
    if (content.wantsFocus && !old.content.wantsFocus) focus.requestFocus();
  }

  @override
  void dispose() {
    widget.host.fieldWriters.remove(_id);
    controller.dispose();
    focus.dispose();
    super.dispose();
  }

  void _focusChanged() => widget.host.send(focus.hasFocus ? HostEvent.focusGained : HostEvent.focusLost, _id);

  /// The user changed the text, the selection or the composition. Swift gets it in this call and may answer in it.
  void _edited() {
    final value = controller.value;
    if (_isWriting || value == _known) return;
    _known = value;
    widget.host.sendEdit(_id, value);
  }

  void _write(String text, int start, int end, {required bool fromApp}) {
    final current = controller.value;
    final hasSelection = start >= 0 && end <= text.length;
    // An equal value never touches the input method.
    if (current.text == text && (!hasSelection || (current.selection.start == start && current.selection.end == end))) return;
    final composes = current.isComposingRangeValid && !current.composing.isCollapsed;
    if (composes) {
      assert(fromApp, 'Swift keeps a transformed value to itself while the user composes');
      endedCompositions++;
    }
    final selection = hasSelection
        ? TextSelection(baseOffset: start, extentOffset: end)
        : TextSelection.collapsed(offset: current.selection.isValid ? current.selection.end.clamp(0, text.length) : text.length);
    _isWriting = true;
    controller.value = _known = TextEditingValue(text: text, selection: selection);
    _isWriting = false;
  }

  @override
  Widget build(BuildContext context) {
    final content = widget.content, font = content.font;
    final editor = EditableText(
      controller: controller,
      focusNode: focus,
      readOnly: !content.isEnabled,
      obscureText: content.isSecure,
      maxLines: content.isMultiline ? null : 1,
      style: TextStyle(color: content.color, fontSize: font.size, fontWeight: font.fontWeight, fontStyle: font.fontStyle, fontFamily: font.family),
      cursorColor: const Color(0xFF007AFF),
      backgroundCursorColor: const Color(0xFF8E8E93),
      onSubmitted: (_) => widget.host.send(HostEvent.submit, _id),
      onEditingComplete: () {},
      selectionControls: null,
      autocorrect: true,
      enableSuggestions: true,
      keyboardType: content.isMultiline ? TextInputType.multiline : TextInputType.text,
    );
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: focus.requestFocus,
      child: Stack(
        children: [
          ListenableBuilder(
            listenable: controller,
            builder: (_, _) => controller.text.isEmpty
                ? Text(content.placeholder, maxLines: 1, style: editor.style.copyWith(color: const Color(0x4D3C3C43)))
                : const SizedBox.shrink(),
          ),
          editor,
        ],
      ),
    );
  }
}
