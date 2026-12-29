import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/models/platform_model.dart';

const _kItemsOption = 'phone-screen-items';

/// Where one thing on the screen is and how it looks. No place: its usual one.
class ItemLook {
  /// Its middle, as parts of the screen's width and height.
  final Offset? at;
  final double size, opacity;
  const ItemLook({this.at, this.size = 1, this.opacity = 1});

  static const smallest = 0.6, biggest = 2.2, faintest = 0.15;

  ItemLook copyWith({Offset? at, double? size, double? opacity}) => ItemLook(
      at: at ?? this.at,
      size: (size ?? this.size).clamp(smallest, biggest),
      opacity: (opacity ?? this.opacity).clamp(faintest, 1.0));

  Map<String, Object> toJson() => {
        if (at != null) 'x': double.parse(at!.dx.toStringAsFixed(4)),
        if (at != null) 'y': double.parse(at!.dy.toStringAsFixed(4)),
        's': double.parse(size.toStringAsFixed(3)),
        'o': double.parse(opacity.toStringAsFixed(3)),
      };

  static ItemLook of(Map j) {
    double? n(String k) {
      final v = j[k];
      return v is num && v.isFinite ? v.toDouble() : null;
    }

    final x = n('x'), y = n('y');
    return const ItemLook().copyWith(
        at: x == null || y == null
            ? null
            : Offset(x.clamp(0.0, 1.0), y.clamp(0.0, 1.0)),
        size: n('s'),
        opacity: n('o'));
  }
}

/// The user's own layout of what floats over the Mac's picture; one for the phone held
/// sideways and one for upright. A null look: taken off the screen.
class ScreenItems extends ChangeNotifier {
  static final ScreenItems shared = ScreenItems._();
  ScreenItems._();

  /// There from the start; anything else only once added.
  static const own = [
    'scroll',
    'stick',
    'panel',
    'read',
    'stop',
    'left',
    'right',
    'mic',
    'flow',
    'enter',
    'erase',
  ];

  var _looks = <String, ItemLook?>{};
  bool? _upright;

  /// Being arranged: touches move things and don't reach the Mac.
  final editing = ValueNotifier(false);
  String? selected;

  /// As laid out last, for moving them.
  Size box = Size.zero;
  final rects = <String, Rect>{};

  /// The layout, and the places from before there was one.
  final _history = <(String, List<String>)>[];
  bool get canUndo => _history.isNotEmpty;

  String get _option =>
      _upright == true ? '$_kItemsOption-upright' : _kItemsOption;

  /// Before laying out. Not a change anyone needs to be told of.
  void hold({required bool upright, bool again = false}) {
    if (_upright == upright && !again) return;
    _upright = upright;
    _history.clear();
    selected = null;
    _grabbed = null;
    rects.clear();
    _looks = _parse(bind.mainGetLocalOption(key: _option));
  }

  static Map<String, ItemLook?> _parse(String s) {
    if (s.isEmpty) return {};
    try {
      return {
        for (final e in (jsonDecode(s) as Map).entries)
          '${e.key}': e.value is Map ? ItemLook.of(e.value as Map) : null
      };
    } catch (e) {
      debugPrint('Screen layout: $e');
      return {};
    }
  }

  String get _text => jsonEncode(_looks);

  List<String> get _oldOptions => [
        for (final o in const ['phone-scroll-pad-at', 'phone-stick-place'])
          _upright == true ? '$o-upright' : o
      ];
  (String, List<String>) get _state => (
        _text,
        [for (final o in _oldOptions) bind.mainGetLocalOption(key: o)]
      );
  static bool _same((String, List<String>) a, (String, List<String>) b) =>
      a.$1 == b.$1 && a.$2.join('|') == b.$2.join('|');

  void _setOld(List<String> values) {
    final options = _oldOptions;
    for (var i = 0; i < options.length; i++) {
      bind.mainSetLocalOption(key: options[i], value: values[i]);
    }
  }

  void _save() =>
      bind.mainSetLocalOption(key: _option, value: _looks.isEmpty ? '' : _text);

  /// Null: not on the screen.
  ItemLook? look(String id) => _looks.containsKey(id) || !own.contains(id)
      ? _looks[id]
      : const ItemLook();

  Iterable<String> get shown sync* {
    yield* own.where((id) => look(id) != null);
    yield* _looks.keys.where((id) => !own.contains(id) && _looks[id] != null);
  }

  void edit() {
    _grabbed = null;
    lineX = lineY = null;
    _history.clear();
    selected = null;
    editing.value = true;
    notifyListeners();
  }

  void finish() {
    if (!editing.value) return;
    drop();
    _save();
    editing.value = false;
    selected = null;
    _history.clear();
    notifyListeners();
  }

  void select(String? id) {
    selected = id;
    notifyListeners();
  }

  /// Before a change, so that it can be undone.
  void mark() {
    if (!editing.value) return;
    final now = _state;
    if (_history.isEmpty || !_same(_history.last, now)) _history.add(now);
    if (_history.length > 50) _history.removeAt(0);
  }

  void undo() {
    if (_history.isEmpty) return;
    var to = _history.removeLast();
    // A touch that changed nothing left one too.
    while (_same(to, _state) && _history.isNotEmpty) {
      to = _history.removeLast();
    }
    _looks = _parse(to.$1);
    _setOld(to.$2);
    if (selected != null && look(selected!) == null) selected = null;
    _save();
    notifyListeners();
  }

  void set(String id, ItemLook look, {bool save = false}) {
    _looks[id] = look;
    if (save) _save();
    notifyListeners();
  }

  void remove(String id) {
    if (id == 'panel') return; // the only way back to the panel
    mark();
    if (own.contains(id)) {
      _looks[id] = null;
    } else {
      _looks.remove(id);
    }
    rects.remove(id);
    if (selected == id) selected = null;
    _save();
    notifyListeners();
  }

  /// Back at its usual place, or in a free spot around the middle.
  void add(String id, Size size) {
    mark();
    if (own.contains(id)) {
      _looks.remove(id);
    } else {
      _looks[id] = ItemLook(at: _free(size));
    }
    selected = id;
    _save();
    notifyListeners();
  }

  Offset _free(Size size) {
    if (box.isEmpty) return const Offset(0.5, 0.5);
    final taken = [for (final id in shown) rects[id]].whereType<Rect>();
    final w = size.width + 10, h = size.height + 10;
    // Row by row from the middle down, each from the middle out.
    for (var row = 0; row < 12; row++) {
      final y =
          box.height * 0.55 + (row.isEven ? 1 : -1) * ((row + 1) ~/ 2) * h;
      for (var i = 0; i < 12; i++) {
        final x = box.width / 2 + (i.isEven ? 1 : -1) * ((i + 1) ~/ 2) * w;
        final r = Rect.fromCenter(
            center: Offset(x, y), width: size.width, height: size.height);
        if (r.left < 0 || r.top < 0 || r.right > box.width) continue;
        if (r.bottom > box.height || taken.any(r.overlaps)) continue;
        return Offset(x / box.width, y / box.height);
      }
    }
    return const Offset(0.5, 0.5);
  }

  /// All as it came, in this orientation.
  void reset() {
    mark();
    _looks = {};
    selected = null;
    _setOld(const ['', '']);
    _save();
    notifyListeners();
  }

  // Moving, by the editor or by the thing's own grip.

  String? _grabbed;
  Offset _from = Offset.zero;
  bool _moved = false;

  /// Lines it has just lined up with: a place across, a place down.
  double? lineX, lineY;
  bool get moving => _grabbed != null;

  void grab(String id) {
    final r = rects[id];
    if (r == null) return;
    mark();
    _grabbed = id;
    _from = r.center;
    _moved = false;
    notifyListeners();
  }

  /// `total`: from where it was grabbed.
  void drag(Offset total) {
    final id = _grabbed, r = rects[id];
    if (id == null || r == null || box.isEmpty) return;
    var to = _from + total;
    lineX = lineY = null;
    if (editing.value) {
      const near = 5.0;
      final others = [
        Offset(box.width / 2, box.height / 2),
        for (final o in shown)
          if (o != id && rects[o] != null) rects[o]!.center,
      ];
      double? close(double v, Iterable<double> all) {
        double? best;
        for (final a in all) {
          if ((a - v).abs() <= near &&
              (best == null || (a - v).abs() < (best - v).abs())) best = a;
        }
        return best;
      }

      lineX = close(to.dx, others.map((o) => o.dx));
      lineY = close(to.dy, others.map((o) => o.dy));
      to = Offset(lineX ?? to.dx, lineY ?? to.dy);
    }
    to = inside(to, r.size);
    _moved = true;
    set(id,
        look(id)!.copyWith(at: Offset(to.dx / box.width, to.dy / box.height)));
  }

  void drop() {
    if (_grabbed == null) return;
    _grabbed = null;
    lineX = lineY = null;
    if (_moved) _save();
    notifyListeners();
  }

  /// The thing went away under the finger: nothing would drop it. Silent, as this comes
  /// while the screen is being taken apart.
  void letGo(String id) {
    if (_grabbed != id) return;
    _grabbed = null;
    lineX = lineY = null;
    if (_moved) _save();
  }

  /// The middle nearest to `at` with all of it on the screen.
  Offset inside(Offset at, Size size, {double left = 0}) {
    double fit(double v, double low, double high) =>
        high < low ? (low + high) / 2 : v.clamp(low, high);
    return Offset(fit(at.dx, left + size.width / 2, box.width - size.width / 2),
        fit(at.dy, size.height / 2, box.height - size.height / 2));
  }
}
