import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/physics.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/mobile/widgets/earshot_link.dart';
import 'package:flutter_hbb/mobile/widgets/fast_lane.dart';
import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_hbb/models/platform_model.dart';

/// Two fingers on the picture work like on the Mac's own trackpad: apart or together zooms
/// in the Mac's app, a slide scrolls it both ways and rolls on after a flick. In Touch mode
/// it happens where the fingers are, in Pointer mode where the pointer is.
class TrackpadTouch {
  final FFI ffi;
  TrackpadTouch(this.ffi);

  static const _slowest = 40.0, _fastest = 5000.0;

  _TwoFingers? _fingers;
  Timer? _roll;

  /// Goes up with every touch.
  int _touches = 0;

  bool get on =>
      FastLane.shared.trackpadOn &&
      ffi.ffiModel.keyboard &&
      !ffi.ffiModel.viewOnly &&
      ffi.ffiModel.pi.platform == kPeerPlatformMacOS;

  void start() {
    stopRolling();
    _fingers?.end();
    _fingers = null;
  }

  void update(ScaleUpdateDetails d) {
    // One was lifted: what the other still does is no gesture.
    if (d.pointerCount != 2) return;
    // The lane went away: should it come back, this starts afresh.
    if (!on) {
      start();
      return;
    }
    (_fingers ??= _TwoFingers(ffi, d.localFocalPoint, d.scale)).update(d);
  }

  void end(ScaleEndDetails d) {
    final f = _fingers;
    _fingers = null;
    if (f == null) return;
    f.end();
    if (f.zooming != false) return;
    final touches = _touches;
    f._placed?.then((ok) {
      // Not if the fingers weren't on the picture, or another one came down.
      if (ok && touches == _touches) _flick(d.velocity.pixelsPerSecond);
    });
  }

  void _flick(Offset velocity) {
    final speed = velocity.distance;
    if (speed < 300) return;
    final way = velocity / speed;
    final sim = FrictionSimulation(0.05, 0, speed.clamp(0, _fastest));
    final scroll = _Scroll(ffi);
    final watch = Stopwatch()..start();
    var gone = 0.0;
    _roll = Timer.periodic(const Duration(milliseconds: 16), (timer) {
      final t = watch.elapsedMicroseconds / Duration.microsecondsPerSecond;
      final to = sim.x(t);
      scroll.by(way * (to - gone));
      gone = to;
      if (sim.dx(t) < _slowest || !on) timer.cancel();
    });
  }

  void stopRolling() {
    _touches++;
    _roll?.cancel();
    _roll = null;
  }

  void dispose() => start();
}

/// From two fingers down until one is lifted. It either zooms or scrolls, whichever the
/// fingers do first, so that a slide never zooms a little too.
class _TwoFingers {
  /// How far fingers go, in phone pixels, before it's clear what they do.
  static const _clear = 8.0;

  /// About how far apart two fingers are, to compare the two.
  static const _apart = 120.0;

  /// Touch screens report each finger, 120 times a second or more.
  static const _every = Duration(milliseconds: 10);

  final FFI ffi;
  final Offset _from;
  Offset _at;
  double _scale;
  final double _startScale;

  /// Null until it's clear.
  bool? zooming;

  /// The pointer is where the fingers are. False: they aren't on the picture.
  Future<bool>? _placed;
  double _zoom = 1;
  Offset _slide = Offset.zero;
  Timer? _wait;
  late final _scroll = _Scroll(ffi);

  _TwoFingers(this.ffi, this._from, this._scale)
      : _at = _from,
        _startScale = _scale;

  void update(ScaleUpdateDetails d) {
    if (d.scale <= 0 || _startScale <= 0) return;
    if (zooming == null) {
      final apart = (d.scale / _startScale - 1).abs() * _apart;
      final moved = (d.localFocalPoint - _from).distance;
      if (apart < _clear && moved < _clear) return;
      zooming = apart > moved;
      _placed = ffi.ffiModel.touchMode
          ? ffi.cursorModel.move(_from.dx, _from.dy)
          : Future.value(true);
    }
    _zoom *= d.scale / _scale;
    _scale = d.scale;
    _slide += d.localFocalPoint - _at;
    _at = d.localFocalPoint;
    if (_wait == null) {
      _send();
      _wait = Timer(_every, _again);
    }
  }

  void _again() {
    _wait = null;
    if (_zoom == 1 && _slide == Offset.zero) return;
    _send();
    _wait = Timer(_every, _again);
  }

  void _send() {
    final zoom = _zoom, slide = _slide;
    _zoom = 1;
    _slide = Offset.zero;
    _placed?.then((ok) {
      if (!ok) return;
      zooming! ? FastLane.shared.pinch(zoom - 1) : _scroll.by(slide);
    });
  }

  void end() {
    _wait?.cancel();
    _wait = null;
    if (zooming == null) return;
    _send();
    if (zooming!) {
      _placed?.then((ok) {
        if (ok) FastLane.shared.pinchEnded();
      });
    }
  }
}

/// Scrolls the Mac as far as the fingers go on the picture, so it stays under them.
class _Scroll {
  final FFI ffi;
  Offset _unsent = Offset.zero;
  _Scroll(this.ffi);

  void by(Offset fingers) {
    final canvas = ffi.canvasModel;
    // Phone pixels to picture pixels, to the Mac's points.
    final scale = canvas.scale > 0 ? canvas.scale : 1.0;
    final wide = canvas.getDisplayWidth(), points = EarshotLink.shared.screenW;
    _unsent += fingers / scale * (wide > 0 && points > 0 ? points / wide : 1);
    final x = _unsent.dx.truncate(), y = _unsent.dy.truncate();
    if (x == 0 && y == 0) return;
    _unsent -= Offset(x.toDouble(), y.toDouble());
    bind.sessionSendMouse(
        sessionId: ffi.sessionId,
        msg: '{"type": "trackpad", "x": "$x", "y": "$y"}');
  }
}
