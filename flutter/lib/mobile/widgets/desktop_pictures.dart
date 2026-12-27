import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_hbb/models/model.dart';
import 'package:provider/provider.dart';

/// The last picture of each of the Mac's desktops. On a switch the one of the desktop we
/// go to shows at once, until the Mac's own picture of it is here. Only in memory, and
/// gone with the connection.
class DesktopPictures extends ChangeNotifier {
  static final DesktopPictures shared = DesktopPictures._();
  DesktopPictures._();

  static const _widest = 1280, _most = 8;

  final _kept = <int, ui.Image>{};

  /// What each of those looked like, as some of its pixels.
  final _marks = <int, List<int>>{};

  /// The desktop whose own picture is surely the one here now.
  int? seen;
  int _count = 0;

  /// The desktop we're on the way to, or just reached: named on the screen.
  (int, int)? label;

  /// Shown over the Mac's picture, or null.
  ui.Image? get cover => _going == null ? null : _kept[_going];

  int? _going;
  bool _there = false, _new = false;
  Timer? _giveUp, _unlabel;

  /// Some of the latest picture's pixels, and of the one when we left.
  List<int> _last = const [], _before = const [];

  /// Off from `from` to `to`; `now` is what's on the screen. `sure`: it is `from`.
  void leave(ui.Image? now, int from, int to, int count, {required bool sure}) {
    if (count != _count) _forget();
    _count = count;
    if (sure && now != null && _going == null) {
      _marks[from] = _last;
      _keep(from, now);
    }
    seen = null;
    _going = to;
    _there = _new = false;
    _before = _last;
    label = (to, count);
    _unlabel?.cancel();
    _wait(const Duration(milliseconds: 2500));
    notifyListeners();
  }

  /// The Mac says which desktop it's on.
  void told(int at, int count) {
    if (at != seen) seen = null;
    if (count != _count) {
      _forget();
      _count = count;
      if (_going != null) _lift();
      return;
    }
    if (_going != at) return;
    _there = true;
    if (_new) return _arrived();
    // It may look just like the one we left.
    _wait(const Duration(milliseconds: 2000));
  }

  void _wait(Duration t) {
    _giveUp?.cancel();
    _giveUp = Timer(t, _lift);
  }

  /// A picture came in, not shown yet. True: it's the new desktop.
  bool came(Uint8List pixels) {
    const samples = 400;
    final all = pixels.length ~/ 4;
    if (all < samples) return false;
    _last = List.generate(samples, (i) {
      // Scattered all over, whatever the row's length.
      final p = (i * 2654435761) % all * 4;
      return pixels[p] + pixels[p + 1] + pixels[p + 2];
    }, growable: false);
    if (_going == null) return false;
    if (_before.length != _last.length) return true;
    final away = _unlike(_last, _before);
    if (away <= samples * 0.04) return false;
    final to = _marks[_going];
    if (to == null) return true;
    // A film on the desktop we left changes too, and so does one passed on the way:
    // it has to look more like the one we go to than like any other.
    final off = _unlike(_last, to);
    return off < away &&
        _marks.entries
            .every((m) => m.key == _going || off <= _unlike(_last, m.value));
  }

  static int _unlike(List<int> a, List<int> b) {
    if (a.length != b.length) return a.length;
    var n = 0;
    for (var i = 0; i < a.length; i++) {
      // More than what a rougher or finer picture of the same thing makes.
      if ((a[i] - b[i]).abs() > 60) n++;
    }
    return n;
  }

  /// That picture is on the screen now.
  void shown(bool isNew) {
    if (!isNew || _going == null) return;
    _new = true;
    if (_there) _arrived();
  }

  void _arrived() {
    seen = _going;
    _lift();
  }

  void _lift() {
    _giveUp?.cancel();
    _going = null;
    _unlabel?.cancel();
    _unlabel = Timer(const Duration(milliseconds: 700), () {
      label = null;
      notifyListeners();
    });
    notifyListeners();
  }

  Future<void> _keep(int at, ui.Image now) async {
    final copy = now.clone();
    _kept.remove(at)?.dispose();
    _kept[at] = copy;
    if (_kept.length > _most) {
      final first = _kept.keys.first;
      _marks.remove(first);
      _kept.remove(first)?.dispose();
    }
    if (copy.width <= _widest) return;
    final size = Size(_widest.toDouble(),
        (copy.height * _widest / copy.width).roundToDouble());
    final recorder = ui.PictureRecorder();
    Canvas(recorder).drawImageRect(
        copy,
        Offset.zero & Size(copy.width.toDouble(), copy.height.toDouble()),
        Offset.zero & size,
        Paint()..filterQuality = FilterQuality.medium);
    final picture = recorder.endRecording();
    final small =
        await picture.toImage(size.width.toInt(), size.height.toInt());
    picture.dispose();
    if (!identical(_kept[at], copy)) return small.dispose();
    _kept[at] = small;
    copy.dispose();
    if (_going == at) notifyListeners();
  }

  void _forget() {
    for (final i in _kept.values) {
      i.dispose();
    }
    _kept.clear();
    _marks.clear();
    seen = null;
  }

  void clear() {
    _giveUp?.cancel();
    _unlabel?.cancel();
    _forget();
    _going = null;
    label = null;
    _last = _before = const [];
    _count = 0;
    notifyListeners();
  }
}

/// Draws the remembered desktop exactly over the Mac's picture.
class DesktopCover extends StatelessWidget {
  const DesktopCover({Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: DesktopPictures.shared,
        builder: (context, _) {
          final cover = DesktopPictures.shared.cover;
          final image = Provider.of<ImageModel>(context).image;
          final c = Provider.of<CanvasModel>(context);
          if (cover == null || image == null) return const SizedBox.shrink();
          return IgnorePointer(
            child: CustomPaint(
              size: Size.infinite,
              painter: _CoverPainter(
                  cover,
                  Rect.fromLTWH(c.x, c.y + c.getAdjustY(),
                      image.width * c.scale, image.height * c.scale)),
            ),
          );
        },
      );
}

class _CoverPainter extends CustomPainter {
  final ui.Image image;
  final Rect at;
  _CoverPainter(this.image, this.at);

  @override
  void paint(Canvas canvas, Size size) => canvas.drawImageRect(
      image,
      Offset.zero & Size(image.width.toDouble(), image.height.toDouble()),
      at,
      Paint()..filterQuality = FilterQuality.medium);

  @override
  bool shouldRepaint(_CoverPainter old) => old.image != image || old.at != at;
}

/// "Desktop 3 of 5", from the tap until it's there.
class DesktopLabel extends StatelessWidget {
  const DesktopLabel({Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) => IgnorePointer(
        child: AnimatedBuilder(
          animation: DesktopPictures.shared,
          builder: (context, _) {
            final l = DesktopPictures.shared.label;
            return AnimatedSwitcher(
              duration: const Duration(milliseconds: 120),
              child: l == null
                  ? const SizedBox.shrink()
                  : Container(
                      key: const Key('desktop-label'),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 6),
                      decoration: BoxDecoration(
                        color: Colors.black.withOpacity(0.6),
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Text('Desktop ${l.$1 + 1} of ${l.$2}',
                          textScaler: TextScaler.noScaling,
                          style: const TextStyle(
                              fontSize: 13,
                              color: Colors.white,
                              decoration: TextDecoration.none)),
                    ),
            );
          },
        ),
      );
}
