import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Camera2 writes directly into the registry texture. Only stream geometry crosses this channel.
class CaptureTexture extends StatefulWidget {
  const CaptureTexture(this.id, {super.key, required this.fill});
  final int id;
  final bool fill;

  @override
  State<CaptureTexture> createState() => _CaptureTextureState();
}

class _CaptureTextureState extends State<CaptureTexture> with WidgetsBindingObserver {
  static const channel = MethodChannel('dev.swift_host/capture');
  List<int>? geometry;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _update();
  }

  @override
  void didUpdateWidget(CaptureTexture oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.id != widget.id) {
      geometry = null;
      _update();
    }
  }

  @override
  void didChangeMetrics() => _update();

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _update();
  }

  Future<void> _update() async {
    final id = widget.id;
    final value = await channel.invokeListMethod<int>('geometry', id);
    if (mounted && widget.id == id) setState(() => geometry = value);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final g = geometry;
    if (g == null) return const SizedBox.shrink();
    return FittedBox(
      fit: widget.fill ? BoxFit.cover : BoxFit.contain,
      clipBehavior: Clip.hardEdge,
      child: RotatedBox(
        quarterTurns: g[2],
        child: SizedBox(width: g[0].toDouble(), height: g[1].toDouble(), child: Texture(textureId: widget.id)),
      ),
    );
  }
}
