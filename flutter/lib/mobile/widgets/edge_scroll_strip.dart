import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_hbb/models/platform_model.dart';

const _kScrollReversedOption = 'phone-edge-scroll-reversed';
const _kScrollPlaceOption = 'phone-scroll-pad-at';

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

/// See-through scroll pad on the right, clear of the screen edge (where a thumb slips off
/// and Android takes swipes as Back). Slide on it to scroll like a laptop trackpad: finger
/// down shows what's above, sideways scrolls sideways, and a flick keeps rolling until
/// touched. Double-tap flips the direction; hold, then drag, moves the pad.
/// It fills its parent but takes only the touches on the pad itself, outside the canvas
/// gesture region, so it never clicks, drags or zooms.
class ScrollPad extends StatefulWidget {
  final FFI ffi;
  const ScrollPad({Key? key, required this.ffi}) : super(key: key);

  static const double width = 60;
  static const double maxHeight = 230;

  /// Free space kept to the right edge.
  static const double edge = 24;

  @override
  State<ScrollPad> createState() => _ScrollPadState();
}

class _ScrollPadState extends State<ScrollPad>
    with SingleTickerProviderStateMixin {
  /// Slightly faster than the finger: the pad is shorter than the screen.
  static const _gain = 1.6;
  static const _slowest = 40.0, _fastest = 5000.0;

  bool _active = false;
  bool _moving = false;
  Offset _unsent = Offset.zero;
  bool _reversed = bind.mainGetLocalOption(key: _kScrollReversedOption) == 'Y';
  bool? _upright;
  Offset _at = Offset.zero;

  late final Ticker _roll;
  FrictionSimulation? _rolling;
  Offset _direction = Offset.zero;
  double _rolled = 0;
  Offset _movedBy = Offset.zero;

  String get _placeOption =>
      _upright == true ? '$_kScrollPlaceOption-upright' : _kScrollPlaceOption;

  /// Where the pad sits in the free space, 0 to 1 each way. Upright it starts at the
  /// bottom, below the picture.
  Offset _savedPlace() {
    final v = bind
        .mainGetLocalOption(key: _placeOption)
        .split(',')
        .map(double.tryParse)
        .toList();
    return v.length == 2 && v[0] != null && v[1] != null
        ? Offset(v[0]!.clamp(0.0, 1.0), v[1]!.clamp(0.0, 1.0))
        : Offset(1, _upright == true ? 1 : 0.5);
  }

  @override
  void initState() {
    super.initState();
    _roll = createTicker(_rollOn);
  }

  @override
  void dispose() {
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
    if (_active != v) setState(() => _active = v);
    if (v) _unsent = Offset.zero;
  }

  void _savePlace() {
    setState(() => _moving = false);
    bind.mainSetLocalOption(
        key: _placeOption,
        value: '${_at.dx.toStringAsFixed(3)},${_at.dy.toStringAsFixed(3)}');
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final upright =
            MediaQuery.of(context).orientation == Orientation.portrait;
        if (upright != _upright) {
          _upright = upright;
          _at = _savedPlace();
        }
        final height =
            math.max(80.0, math.min(ScrollPad.maxHeight, box.maxHeight - 16));
        final free = Size(
            math.max(1, box.maxWidth - ScrollPad.width - ScrollPad.edge),
            math.max(1, box.maxHeight - height));
        return Stack(children: [
          Positioned(
            left: _at.dx * free.width,
            top: _at.dy * free.height,
            width: ScrollPad.width,
            height: height,
            child: Listener(
              onPointerDown: (_) => _stopRolling(),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onDoubleTap: _flip,
                onPanStart: (_) => _setActive(true),
                onPanUpdate: (d) => _scroll(d.delta),
                onPanEnd: (d) {
                  _setActive(false);
                  _flick(d.velocity.pixelsPerSecond);
                },
                onPanCancel: () => _setActive(false),
                onLongPressStart: (_) {
                  HapticFeedback.mediumImpact();
                  setState(() => _moving = true);
                },
                onLongPressMoveUpdate: (d) => setState(() {
                  final by = d.offsetFromOrigin - _movedBy;
                  _movedBy = d.offsetFromOrigin;
                  _at = Offset(
                      (_at.dx + by.dx / free.width).clamp(0.0, 1.0),
                      (_at.dy + by.dy / free.height).clamp(0.0, 1.0));
                }),
                onLongPressEnd: (_) {
                  _movedBy = Offset.zero;
                  _savePlace();
                },
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 150),
                  decoration: BoxDecoration(
                    color: _moving
                        ? const Color(0xFF378ADD).withOpacity(0.6)
                        : _active
                            ? Colors.white.withOpacity(0.35)
                            : Colors.black.withOpacity(0.35),
                    borderRadius: BorderRadius.circular(ScrollPad.width / 2),
                    border: Border.all(color: Colors.white38),
                  ),
                  child: const Column(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Icon(Icons.keyboard_arrow_up,
                          size: 28, color: Colors.white),
                      Icon(Icons.drag_handle, size: 20, color: Colors.white54),
                      Icon(Icons.keyboard_arrow_down,
                          size: 28, color: Colors.white),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ]);
      });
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
