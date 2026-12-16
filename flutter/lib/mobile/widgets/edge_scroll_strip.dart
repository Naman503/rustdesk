import 'package:flutter/material.dart';
import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_hbb/models/platform_model.dart';

/// A thin strip along the right edge of the remote view. Sliding one finger inside it
/// scrolls the remote like dragging a scrollbar (smooth). Up/down scrolls vertically, sideways
/// scrolls horizontally. It sits outside the canvas gesture region, so it never clicks,
/// drags or zooms, and two fingers stay free for pinch-zoom.
class EdgeScrollStrip extends StatefulWidget {
  final FFI ffi;
  const EdgeScrollStrip({Key? key, required this.ffi}) : super(key: key);

  /// Touch width of the strip (logical pixels).
  static const double width = 30;

  @override
  State<EdgeScrollStrip> createState() => _EdgeScrollStripState();
}

class _EdgeScrollStripState extends State<EdgeScrollStrip> {
  bool _active = false;
  Offset _unsent = Offset.zero;

  void _scroll(Offset fingerDelta) {
    final ffi = widget.ffi;
    if (ffi.ffiModel.isPeerAndroid || !ffi.ffiModel.keyboard) return;
    // Scrollbar direction: finger down = page moves down (towards the end), like dragging
    // a scrollbar thumb. Convert phone pixels to remote pixels for a predictable speed.
    final scale = ffi.canvasModel.scale;
    _unsent -= fingerDelta / (scale > 0 ? scale : 1.0);
    final x = _unsent.dx.truncate();
    final y = _unsent.dy.truncate();
    if (x == 0 && y == 0) return;
    _unsent -= Offset(x.toDouble(), y.toDouble());
    bind.sessionSendMouse(
        sessionId: ffi.sessionId,
        msg: '{"type": "trackpad", "x": "$x", "y": "$y"}');
  }

  void _setActive(bool v) {
    if (_active != v) setState(() => _active = v);
    if (!v) _unsent = Offset.zero;
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onPanStart: (_) => _setActive(true),
      onPanUpdate: (d) => _scroll(d.delta),
      onPanEnd: (_) => _setActive(false),
      onPanCancel: () => _setActive(false),
      child: Align(
        alignment: Alignment.centerRight,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          width: _active ? 8 : 4,
          margin: const EdgeInsets.only(right: 3, top: 24, bottom: 24),
          decoration: BoxDecoration(
            color: Colors.white.withOpacity(_active ? 0.55 : 0.14),
            borderRadius: BorderRadius.circular(4),
          ),
        ),
      ),
    );
  }
}
