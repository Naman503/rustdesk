import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_hbb/models/platform_model.dart';

const _kScrollReversedOption = 'phone-edge-scroll-reversed';

/// Sends Ctrl+Option+Cmd+Arrow. On the Mac, Lid Control turns it into the real
/// Spaces / Mission Control action (RustDesk's macOS host drops the fn flag that a
/// plain Ctrl+Arrow needs).
void sendDesktopGestureKey(FFI ffi, String key) {
  if (ffi.ffiModel.isPeerAndroid || !ffi.ffiModel.keyboard) return;
  debugPrint("desktop gesture -> Ctrl+Option+Cmd+$key");
  bind.sessionInputKey(
      sessionId: ffi.sessionId,
      name: key,
      down: false,
      press: true,
      alt: true,
      ctrl: true,
      shift: false,
      command: true);
}

Widget _stripLine({required bool active}) => AnimatedContainer(
      duration: const Duration(milliseconds: 150),
      width: active ? 14 : 10,
      margin: const EdgeInsets.only(right: 4, top: 16, bottom: 16),
      decoration: BoxDecoration(
        color: Colors.white.withOpacity(active ? 0.6 : 0.28),
        borderRadius: BorderRadius.circular(7),
        border: Border.all(color: Colors.black.withOpacity(0.35), width: 1),
      ),
    );

/// A thin strip along the right edge of the remote view. Sliding one finger inside it
/// scrolls the remote smoothly, like a laptop trackpad: finger down shows what's above.
/// Sideways scrolls horizontally. Double-tap the strip to flip the direction.
/// It sits outside the canvas gesture region, so it never clicks, drags or zooms.
class EdgeScrollStrip extends StatefulWidget {
  final FFI ffi;
  const EdgeScrollStrip({Key? key, required this.ffi}) : super(key: key);

  /// Touch width of the strip (logical pixels).
  static const double width = 48;

  @override
  State<EdgeScrollStrip> createState() => _EdgeScrollStripState();
}

class _EdgeScrollStripState extends State<EdgeScrollStrip> {
  bool _active = false;
  Offset _unsent = Offset.zero;
  bool _reversed =
      bind.mainGetLocalOption(key: _kScrollReversedOption) == 'Y';

  void _scroll(Offset fingerDelta) {
    final ffi = widget.ffi;
    if (ffi.ffiModel.isPeerAndroid || !ffi.ffiModel.keyboard) return;
    // Convert phone pixels to remote pixels for a predictable speed.
    final scale = ffi.canvasModel.scale;
    final d = fingerDelta / (scale > 0 ? scale : 1.0);
    // Default: content follows the finger (laptop trackpad, finger down shows what's above).
    _unsent += _reversed ? -d : d;
    final x = _unsent.dx.truncate();
    final y = _unsent.dy.truncate();
    if (x == 0 && y == 0) return;
    _unsent -= Offset(x.toDouble(), y.toDouble());
    bind.sessionSendMouse(
        sessionId: ffi.sessionId,
        msg: '{"type": "trackpad", "x": "$x", "y": "$y"}');
  }

  void _flip() {
    setState(() => _reversed = !_reversed);
    bind.mainSetLocalOption(
        key: _kScrollReversedOption, value: _reversed ? 'Y' : '');
    showToast(_reversed
        ? 'Edge scroll: finger down shows what\'s below'
        : 'Edge scroll: finger down shows what\'s above');
  }

  void _setActive(bool v) {
    if (_active != v) setState(() => _active = v);
    if (!v) _unsent = Offset.zero;
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onDoubleTap: _flip,
      onPanStart: (_) => _setActive(true),
      onPanUpdate: (d) => _scroll(d.delta),
      onPanEnd: (_) => _setActive(false),
      onPanCancel: () => _setActive(false),
      child: Align(
        alignment: Alignment.centerRight,
        child: _stripLine(active: _active),
      ),
    );
  }
}

/// A small see-through pad at the bottom of the remote view for switching desktops with
/// one finger (the phone keeps 3+ finger touches for its own gestures):
/// swipe left -> desktop on the right, swipe right -> desktop on the left (like the
/// trackpad), swipe up -> Mission Control, swipe down -> App windows.
class EdgeDesktopStrip extends StatefulWidget {
  final FFI ffi;
  const EdgeDesktopStrip({Key? key, required this.ffi}) : super(key: key);

  /// Touch size of the pad (logical pixels). It sits right of the middle, so the Mac's
  /// Dock stays free to tap.
  static const double width = 150;
  static const double height = 44;

  @override
  State<EdgeDesktopStrip> createState() => _EdgeDesktopStripState();
}

class _EdgeDesktopStripState extends State<EdgeDesktopStrip> {
  bool _active = false;
  bool _fired = false;
  Offset _total = Offset.zero;

  void _update(Offset delta) {
    if (_fired) return;
    _total += delta;
    const horizontal = 50.0, vertical = 25.0;
    String? key;
    if (_total.dx.abs() >= horizontal && _total.dx.abs() >= _total.dy.abs()) {
      key = _total.dx < 0 ? 'VK_RIGHT' : 'VK_LEFT';
    } else if (_total.dy.abs() >= vertical &&
        _total.dy.abs() > _total.dx.abs()) {
      key = _total.dy < 0 ? 'VK_UP' : 'VK_DOWN';
    }
    if (key != null) {
      _fired = true;
      sendDesktopGestureKey(widget.ffi, key);
    }
  }

  void _setActive(bool v) {
    if (_active != v) setState(() => _active = v);
    if (v) {
      _fired = false;
      _total = Offset.zero;
    }
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onPanStart: (_) => _setActive(true),
      onPanUpdate: (d) => _update(d.delta),
      onPanEnd: (_) => _setActive(false),
      onPanCancel: () => _setActive(false),
      child: Align(
        alignment: Alignment.bottomCenter,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          height: 30,
          margin: const EdgeInsets.fromLTRB(4, 0, 4, 6),
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: BoxDecoration(
            color: _active
                ? Colors.white.withOpacity(0.35)
                : Colors.black.withOpacity(0.45),
            borderRadius: BorderRadius.circular(15),
            border: Border.all(color: Colors.white38),
          ),
          child: const Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Icon(Icons.chevron_left, size: 18, color: Colors.white),
              Icon(Icons.desktop_mac, size: 15, color: Colors.white70),
              Icon(Icons.chevron_right, size: 18, color: Colors.white),
            ],
          ),
        ),
      ),
    );
  }
}
