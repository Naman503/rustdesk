import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/mobile/widgets/dictation.dart';
import 'package:flutter_hbb/mobile/widgets/edge_scroll_strip.dart';
import 'package:flutter_hbb/mobile/widgets/pointer_speed.dart';
import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_hbb/models/platform_model.dart';

const _kPlaceOption = 'phone-stick-place';

/// A stick, as in games, that moves the view over the zoomed-in picture with one thumb:
/// push it where you want to look, further is faster. Double-tap shows the whole screen,
/// and again goes back to where you were. The dot at its corner drags the stick itself
/// anywhere on the screen; so does holding it a moment first.
/// Only there while zoomed in. It never touches the Mac.
class MoveStick extends StatefulWidget {
  final FFI ffi;
  const MoveStick({Key? key, required this.ffi}) : super(key: key);

  static const double size = 92;
  static const double knob = 40;

  /// Takes the finger that drags it to another place.
  static const double grip = 34;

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
  static const _hold = Duration(milliseconds: 350);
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
  double _speed = 1;

  /// Parts of the way across and down the screen; null: its usual place.
  Offset? _at;
  Offset _shown = Offset.zero, _startedAt = Offset.zero;

  String get _option =>
      _upright == true ? '$_kPlaceOption-upright' : _kPlaceOption;

  Offset? _savedPlace() {
    final v = bind
        .mainGetLocalOption(key: _option)
        .split(',')
        .map(double.tryParse)
        .toList();
    return v.length == 2 && v[0] != null && v[1] != null
        ? Offset(v[0]!.clamp(0.0, 1.0), v[1]!.clamp(0.0, 1.0))
        : null;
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
    if (v != Offset.zero) _canvas.panBy(-v * (_speed * s));
  }

  void _down(PointerDownEvent e) {
    if (_finger != null) return;
    _finger = e.pointer;
    _from = e.position;
    _pushed = false;
    _speed = PointerSpeed.stick;
    _push = Offset.zero;
    final p = e.localPosition;
    if (p.dx < MoveStick.grip && p.dy < MoveStick.grip) {
      _startMoving();
    } else {
      _holding = Timer(_hold, _startMoving);
      setState(() {});
    }
  }

  void _startMoving() {
    HapticFeedback.mediumImpact();
    _stop();
    setState(() {
      _moving = true;
      _startedAt = _shown;
    });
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
    final at = _at;
    if (_moving) {
      // Only touched: it stays where it was.
      if (at != null) {
        bind.mainSetLocalOption(
            key: _option,
            value: '${at.dx.toStringAsFixed(4)},${at.dy.toStringAsFixed(4)}');
      }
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
          final free = Size(math.max(1, box.maxWidth - MoveStick.size),
              math.max(1, box.maxHeight - MoveStick.size));
          // Usually above the buttons in the right corner, beside the scroll bar.
          final at = _at ??
              Offset(1 - (ScrollPad.width + ScrollPad.margin + 8) / free.width,
                  1 - (MicButton.size + 14) / free.height);
          // Never behind the open panel.
          final left = math.min(1.0, _canvas.mobileLeftInset / free.width);
          _shown = Offset(at.dx.clamp(left, 1.0), at.dy.clamp(0.0, 1.0));
          return Stack(children: [
            Positioned(
              left: _shown.dx * free.width,
              top: _shown.dy * free.height,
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
    return Stack(children: [
      Positioned.fill(
        child: _circle(
            _moving
                ? const Color(0xFF378ADD).withOpacity(0.35)
                : Colors.black.withOpacity(on ? 0.16 : 0.06),
            on ? Colors.white60 : Colors.white38),
      ),
      Center(
        child: Transform.translate(
          offset: knob,
          child: SizedBox(
            key: const Key('stick-knob'),
            width: MoveStick.knob,
            height: MoveStick.knob,
            child: _circle(
                Colors.white.withOpacity(on ? 0.35 : 0.15), Colors.white70),
          ),
        ),
      ),
      Positioned(
        left: 5,
        top: 5,
        width: 14,
        height: 14,
        child: KeyedSubtree(
          key: const Key('stick-grip'),
          child: _circle(_moving ? const Color(0xFF378ADD) : Colors.white60,
              Colors.white70),
        ),
      ),
    ]);
  }

  /// A light line with a thin dark one around it shows on any picture.
  Widget _circle(Color fill, Color line) => DecoratedBox(
        decoration: BoxDecoration(
            shape: BoxShape.circle, border: Border.all(color: Colors.black38)),
        child: Padding(
          padding: const EdgeInsets.all(1),
          child: DecoratedBox(
            decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: fill,
                border: Border.all(color: line)),
            child: const SizedBox.expand(),
          ),
        ),
      );
}
