import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/mobile/widgets/screen_items.dart';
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

/// Slim scroll bar on the right, faint until touched; the space that takes a thumb is
/// wider than what shows. Slide on it to scroll like a laptop trackpad: finger down shows
/// what's above, sideways scrolls sideways, and a flick keeps rolling until touched.
/// Double-tap flips the direction; hold, then drag, moves the bar.
/// It lies outside the canvas gesture region, so it never clicks, drags or zooms.
class ScrollPad extends StatefulWidget {
  final FFI ffi;

  /// How much bigger than usual it is drawn: the finger's way counts as it is.
  final double zoom;
  const ScrollPad({Key? key, required this.ffi, this.zoom = 1})
      : super(key: key);

  static const double width = 44;
  static const double height = 150;

  /// How much of the width shows.
  static const double bar = 20;

  /// Free space kept to the right edge: by the bar, and by the buttons below it.
  static const double margin = 6;
  static const double edge = 24;

  @override
  State<ScrollPad> createState() => _ScrollPadState();
}

class _ScrollPadState extends State<ScrollPad>
    with SingleTickerProviderStateMixin {
  /// Slightly faster than the finger: the pad is shorter than the screen.
  static const _gain = 2.0;
  static const _slowest = 40.0, _fastest = 5000.0;

  bool _active = false;
  bool _moving = false;

  /// Where the grip shows, -1 (top) to 1: it follows the finger, then goes back.
  double _grip = 0;
  Offset _unsent = Offset.zero;
  bool _reversed = bind.mainGetLocalOption(key: _kScrollReversedOption) == 'Y';

  late final Ticker _roll;
  FrictionSimulation? _rolling;
  Offset _direction = Offset.zero;
  double _rolled = 0;

  @override
  void initState() {
    super.initState();
    _roll = createTicker(_rollOn);
  }

  @override
  void dispose() {
    if (_moving) ScreenItems.shared.letGo('scroll');
    _roll.dispose();
    super.dispose();
  }

  void _scroll(Offset fingerDelta) {
    final ffi = widget.ffi;
    if (ffi.ffiModel.isPeerAndroid || !ffi.ffiModel.keyboard) return;
    // Convert phone pixels to remote pixels for a predictable speed.
    final scale = ffi.canvasModel.scale;
    final d = fingerDelta * _gain / (scale > 0 ? scale : 1.0);
    _unsent += _reversed ? -d : d;
    final x = _unsent.dx.truncate();
    final y = _unsent.dy.truncate();
    if (x == 0 && y == 0) return;
    _unsent -= Offset(x.toDouble(), y.toDouble());
    bind.sessionSendMouse(
        sessionId: ffi.sessionId,
        msg: '{"type": "trackpad", "x": "$x", "y": "$y"}');
  }

  void _stopRolling() {
    _roll.stop();
    _rolling = null;
  }

  void _flick(Offset velocity) {
    final speed = velocity.distance;
    if (speed < 300) return;
    _direction = velocity / speed;
    _rolled = 0;
    _rolling = FrictionSimulation(0.05, 0, speed.clamp(0, _fastest));
    _roll.start();
  }

  void _rollOn(Duration elapsed) {
    final r = _rolling;
    if (r == null) return;
    final t = elapsed.inMicroseconds / Duration.microsecondsPerSecond;
    final to = r.x(t);
    _scroll(_direction * (to - _rolled));
    _rolled = to;
    if (r.dx(t) < _slowest) _stopRolling();
  }

  void _flip() {
    setState(() => _reversed = !_reversed);
    bind.mainSetLocalOption(
        key: _kScrollReversedOption, value: _reversed ? 'Y' : '');
    showToast(_reversed
        ? 'Scroll: finger down shows what\'s below'
        : 'Scroll: finger down shows what\'s above');
  }

  void _setActive(bool v) {
    if (_active != v) {
      setState(() {
        _active = v;
        _grip = 0;
      });
    }
    if (v) _unsent = Offset.zero;
  }

  void _endMove() {
    if (!_moving) return;
    ScreenItems.shared.drop();
    setState(() => _moving = false);
  }

  @override
  Widget build(BuildContext context) => Listener(
        onPointerDown: (_) => _stopRolling(),
        // A long press doesn't say when the phone takes the touch away.
        onPointerCancel: (_) => _endMove(),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onDoubleTap: _flip,
          onPanStart: (_) => _setActive(true),
          onPanUpdate: (d) {
            setState(() => _grip =
                (_grip + d.delta.dy / (ScrollPad.height / 2 - 40))
                    .clamp(-1.0, 1.0));
            _scroll(d.delta * widget.zoom);
          },
          onPanEnd: (d) {
            _setActive(false);
            _flick(d.velocity.pixelsPerSecond * widget.zoom);
          },
          onPanCancel: () => _setActive(false),
          onLongPressStart: (_) {
            HapticFeedback.mediumImpact();
            setState(() => _moving = true);
            ScreenItems.shared.grab('scroll');
          },
          onLongPressMoveUpdate: (d) =>
              ScreenItems.shared.drag(d.offsetFromOrigin),
          onLongPressEnd: (_) => _endMove(),
          child: Center(child: _bar(ScrollPad.height)),
        ),
      );

  Widget _bar(double height) {
    final on = _active || _moving;
    final mark = on ? Colors.white : Colors.white54;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 150),
      width: on ? ScrollPad.bar + 8 : ScrollPad.bar,
      height: height,
      decoration: BoxDecoration(
        color: _moving
            ? const Color(0xFF378ADD).withOpacity(0.6)
            : Colors.black.withOpacity(on ? 0.5 : 0.3),
        borderRadius: BorderRadius.circular(ScrollPad.bar),
        border: Border.all(color: on ? Colors.white54 : Colors.white24),
      ),
      child: Column(children: [
        Icon(Icons.keyboard_arrow_up, size: 18, color: mark),
        Expanded(
          child: AnimatedAlign(
            duration: Duration(milliseconds: _active ? 0 : 200),
            alignment: Alignment(0, _grip),
            child: Container(
              width: 6,
              height: 34,
              decoration: BoxDecoration(
                  color: mark, borderRadius: BorderRadius.circular(3)),
            ),
          ),
        ),
        Icon(Icons.keyboard_arrow_down, size: 18, color: mark),
      ]),
    );
  }
}
