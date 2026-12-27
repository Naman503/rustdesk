import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/mobile/widgets/side_panel.dart';
import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_hbb/models/platform_model.dart';

const _kPlaceOption = 'phone-move-stick-at';

/// A stick, as in games, that moves the view over the zoomed-in picture with one thumb:
/// push it where you want to look, further is faster. Double-tap shows the whole screen,
/// and again goes back to where you were. Hold, then drag, moves the stick itself.
/// Only there while zoomed in. It never touches the Mac.
class MoveStick extends StatefulWidget {
  final FFI ffi;
  const MoveStick({Key? key, required this.ffi}) : super(key: key);

  static const double size = 92;
  static const double knob = 40;

  /// Phone pixels a second, pushed all the way.
  static const double fastest = 1500;

  /// How fast the view goes with the thumb `push` from where it touched: nothing for a
  /// resting thumb, fine at first, quick at the end.
  @visibleForTesting
  static Offset speed(Offset push) {
    const rest = 5.0, full = (size - knob) / 2 + 14;
    final far = push.distance;
    if (far <= rest) return Offset.zero;
    final part = math.min(1.0, (far - rest) / (full - rest));
    return push / far * (fastest * math.pow(part, 1.8));
  }

  @override
  State<MoveStick> createState() => _MoveStickState();
}

class _MoveStickState extends State<MoveStick>
    with SingleTickerProviderStateMixin {
  static const _hold = Duration(milliseconds: 500);
  static const _doubleTap = Duration(milliseconds: 300);

  /// A thumb that moved this far is pushing: no tap, and no hold.
  static const _slop = 8.0;

  CanvasModel get _canvas => widget.ffi.canvasModel;

  late final Ticker _ticker;
  Duration _last = Duration.zero;

  int? _finger;
  Offset _from = Offset.zero, _push = Offset.zero;
  bool _pushed = false, _moving = false;
  Timer? _holding;

  /// Runs after a tap: a second one within it makes a double-tap.
  Timer? _tapped;

  bool? _upright;
  Offset _at = const Offset(0, 1);
  Offset _startedAt = Offset.zero;

  String get _option =>
      _upright == true ? '$_kPlaceOption-upright' : _kPlaceOption;

  Offset _savedPlace() {
    final v = bind
        .mainGetLocalOption(key: _option)
        .split(',')
        .map(double.tryParse)
        .toList();
    return v.length == 2 && v[0] != null && v[1] != null
        ? Offset(v[0]!.clamp(0.0, 1.0), v[1]!.clamp(0.0, 1.0))
        : const Offset(0, 1);
  }

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_tick);
  }

  @override
  void dispose() {
    _holding?.cancel();
    _tapped?.cancel();
    _ticker.dispose();
    super.dispose();
  }

  void _tick(Duration now) {
    // A late frame shouldn't make it jump.
    final s = math.min(0.05, (now - _last).inMicroseconds / 1e6);
    _last = now;
    final v = MoveStick.speed(_push);
    // The view goes where the stick points, so the picture goes the other way.
    if (v != Offset.zero) _canvas.panBy(-v * s);
  }

  void _down(PointerDownEvent e) {
    if (_finger != null) return;
    _finger = e.pointer;
    _from = e.position;
    _pushed = false;
    _holding = Timer(_hold, () {
      HapticFeedback.mediumImpact();
      _stop();
      setState(() {
        _moving = true;
        _startedAt = _at;
      });
    });
    setState(() => _push = Offset.zero);
  }

  void _move(PointerMoveEvent e, Size free) {
    // A finger is followed even after the stick is gone.
    if (!mounted || e.pointer != _finger) return;
    final by = e.position - _from;
    if (_moving) {
      setState(() => _at = Offset(
          (_startedAt.dx + by.dx / free.width).clamp(0.0, 1.0),
          (_startedAt.dy + by.dy / free.height).clamp(0.0, 1.0)));
      return;
    }
    if (!_pushed) {
      if (by.distance < _slop) return;
      _pushed = true;
      _holding?.cancel();
      _tapped?.cancel();
      _tapped = null;
      _last = Duration.zero;
      _ticker.start();
    }
    setState(() => _push = by);
  }

  void _up(PointerEvent e) {
    if (!mounted || e.pointer != _finger) return;
    _finger = null;
    _holding?.cancel();
    if (_moving) {
      bind.mainSetLocalOption(
          key: _option,
          value: '${_at.dx.toStringAsFixed(3)},${_at.dy.toStringAsFixed(3)}');
    } else if (_pushed) {
      _canvas.settleBesidePanel();
    } else if (e is PointerUpEvent) {
      if (_tapped != null) {
        _tapped!.cancel();
        _tapped = null;
        HapticFeedback.selectionClick();
        _canvas.toggleWhole();
      } else {
        _tapped = Timer(_doubleTap, () => _tapped = null);
      }
    }
    _stop();
    setState(() => _moving = false);
  }

  void _stop() {
    if (_ticker.isActive) _ticker.stop();
    _push = Offset.zero;
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
      animation: _canvas,
      builder: (context, _) {
        // Never from under a thumb that is on it.
        if (!_canvas.zoomedIn && !_canvas.canZoomBack && _finger == null) {
          return const SizedBox.shrink();
        }
        return LayoutBuilder(builder: (context, box) {
          final upright =
              MediaQuery.of(context).orientation == Orientation.portrait;
          if (upright != _upright) {
            _upright = upright;
            _at = _savedPlace();
          }
          // Right of the open panel, or of the closed one's arrow and reading buttons.
          final left = _canvas.mobileLeftInset > 0
              ? _canvas.mobileLeftInset + 6
              : SidePanel.closedWidth;
          final free = Size(math.max(1, box.maxWidth - left - MoveStick.size),
              math.max(1, box.maxHeight - MoveStick.size));
          return Stack(children: [
            Positioned(
              left: left + _at.dx * free.width,
              top: _at.dy * free.height,
              width: MoveStick.size,
              height: MoveStick.size,
              child: Semantics(
                label: 'Move the view',
                child: Listener(
                  behavior: HitTestBehavior.opaque,
                  onPointerDown: _down,
                  onPointerMove: (e) => _move(e, free),
                  onPointerUp: _up,
                  onPointerCancel: _up,
                  child: _stick(),
                ),
              ),
            ),
          ]);
        });
      });

  Widget _stick() {
    final on = _finger != null;
    const room = (MoveStick.size - MoveStick.knob) / 2 - 2;
    final far = _push.distance;
    final knob = far > room ? _push / far * room : _push;
    return Container(
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: _moving
            ? const Color(0xFF378ADD).withOpacity(0.6)
            : Colors.black.withOpacity(on ? 0.4 : 0.28),
        border: Border.all(color: on ? Colors.white60 : Colors.white30),
      ),
      child: Center(
        child: Transform.translate(
          offset: knob,
          child: Container(
            width: MoveStick.knob,
            height: MoveStick.knob,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: Colors.white.withOpacity(on ? 0.85 : 0.5),
            ),
            child: Icon(_canvas.zoomedIn ? Icons.open_with : Icons.zoom_in,
                size: 22, color: Colors.black54),
          ),
        ),
      ),
    );
  }
}
