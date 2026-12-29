import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:uuid/uuid.dart';

const _kLaneOffOption = 'phone-fast-lane-off';
const _kFastModeOption = 'phone-fast-mode'; // before there were choices
const _kTrackpadOption = 'phone-trackpad';
const _kPictureOption = 'phone-picture';

/// How the Mac's picture is sent: its size, its quality (RustDesk's percentage) and how
/// many pictures a second at most.
class Picture {
  final String size; // full, medium or small
  final int quality, fps;
  const Picture(this.size, this.quality, this.fps);

  static const sharp = Picture('full', 50, 30);
  static const balanced = Picture('medium', 33, 30);
  static const fast = Picture('small', 25, 30);
  static const fastest = Picture('small', 12, 60);

  /// As far as RustDesk on the Mac goes: it takes no quality below 10, nor more pictures.
  /// The Mac's encoder lets a picture out when the next one comes in, so more of them
  /// a second also means each one waits less.
  static const realtime = Picture('small', lowest, 120);
  static const lowest = 10;

  static Picture? parse(String s) {
    final p = s.split(',');
    if (p.length != 3 || !const {'full', 'medium', 'small'}.contains(p[0])) {
      return null;
    }
    final q = int.tryParse(p[1]), f = int.tryParse(p[2]);
    return q == null || f == null ? null : Picture(p[0], q, f);
  }

  Picture copyWith({String? size, int? quality, int? fps}) =>
      Picture(size ?? this.size, quality ?? this.quality, fps ?? this.fps);

  @override
  String toString() => '$size,$quality,$fps';
  @override
  bool operator ==(Object other) =>
      other is Picture && other.toString() == toString();
  @override
  int get hashCode => toString().hashCode;
}

/// Taps, scrolling and keys straight to Earshot on the Mac. RustDesk sends them over the
/// same connection as the picture, so there they wait behind it, for seconds on slow Wi-Fi.
class FastLane extends ChangeNotifier {
  static final FastLane shared = FastLane._();
  FastLane._();

  static const _ch = MethodChannel('earshot_link');

  UuidValue? _session;
  Display? Function()? _display;

  /// 'on', 'ask' (to be allowed on the Mac first), or 'off' (no Earshot to talk to).
  String control = 'off';

  /// The Mac is sending a smaller picture and fades between desktops.
  bool fastMode = false;

  /// Chosen on this phone. Null: never chosen, RustDesk's own settings.
  Picture? picture;

  /// Switched off on this phone: input goes RustDesk's usual way.
  bool wanted = true;
  bool get on => control == 'on' && wanted;

  /// Two fingers on the picture zoom and scroll in the Mac's apps instead of moving the
  /// picture. Only over the fast lane: RustDesk has no zoom for the Mac.
  bool trackpad = false;
  bool get trackpadOn => trackpad && on;

  /// Our own pointer moves, in picture pixels, to know them when RustDesk reports them back.
  final _moves = <(DateTime, Offset)>[];

  /// Asked for, not answered yet: the number the Mac shows with its question.
  String? askingCode;

  /// When input last went the usual way: it may still be waiting there.
  DateTime? _slowAt;
  static const _settle = Duration(milliseconds: 1500);

  /// Buttons and keys held down, and whether their press took the fast lane.
  final _held = <String, bool>{};
  DateTime? _sentAt;

  @visibleForTesting
  DateTime Function() now = DateTime.now;

  void attach(UuidValue session, Display? Function() display) {
    _session = session;
    _display = display;
    _dark = exposed = false;
    _held.clear();
    _slowAt = null;
    wanted = bind.mainGetLocalOption(key: _kLaneOffOption) != 'Y';
    trackpad = bind.mainGetLocalOption(key: _kTrackpadOption) == 'Y';
    picture = Picture.parse(bind.mainGetLocalOption(key: _kPictureOption)) ??
        (bind.mainGetLocalOption(key: _kFastModeOption) == 'Y'
            ? Picture.fast
            : null);
  }

  void detach(UuidValue session) {
    if (_session != session) return;
    _session = null;
    _display = null;
    // Left on purpose: no need to wait whether the phone comes back.
    setDark(false);
    _sentAt = null;
    lost();
  }

  void lost() {
    final at = _sentAt;
    if (control == 'on' && at != null && now().difference(at).inSeconds < 7) {
      showToast('The connection dropped for a moment: '
          'check that your last taps arrived');
    }
    control = 'off';
    fastMode = false;
    exposed = false;
    askingCode = null;
    _sentAt = null;
    _moves.clear();
    // Earshot lets go of what it held.
    _held.removeWhere((_, fast) => fast);
    notifyListeners();
  }

  void told(Map<String, dynamic> j) {
    final was = control;
    control = j['control'] as String? ?? 'off';
    fastMode = j['fast'] == true;
    askingCode = null;
    // The size stays as chosen; the Mac undoes it whenever the phone leaves.
    if (was != 'on' && control == 'on') {
      // First, so nothing shows while the size changes.
      if (_dark) _ch.invokeMethod('dark', {'on': true});
      _sendSize();
    }
    notifyListeners();
  }

  /// Ask on the Mac's screen whether this phone may control it.
  Future<void> ask() async {
    setWanted(true);
    askingCode = await _ch.invokeMethod<String>('askControl');
    notifyListeners();
    showToast(askingCode == null
        ? 'Could not ask the Mac. Try again.'
        : 'On the Mac, tap Allow if it shows $askingCode');
  }

  void setWanted(bool v) {
    wanted = v;
    if (!v) _moves.clear();
    bind.mainSetLocalOption(key: _kLaneOffOption, value: v ? '' : 'Y');
    notifyListeners();
  }

  void setTrackpad(bool v) {
    if (v && !wanted) setWanted(true);
    trackpad = v;
    bind.mainSetLocalOption(key: _kTrackpadOption, value: v ? 'Y' : '');
    notifyListeners();
  }

  /// RustDesk keeps quality and pictures a second for the next time by itself.
  void setPicture(Picture p) {
    final session = _session;
    if (session == null) return;
    final was = picture;
    picture = p;
    bind.mainSetLocalOption(key: _kPictureOption, value: '$p');
    if (p.quality != was?.quality) {
      bind.sessionSetCustomImageQuality(sessionId: session, value: p.quality);
    }
    if (p.fps != was?.fps) {
      bind.sessionSetCustomFps(sessionId: session, fps: p.fps);
    }
    if (control == 'on') _sendSize();
    notifyListeners();
  }

  /// The laptop's own backlight off, besides RustDesk's black picture: that comes back for
  /// a moment when the screen changes its size or the connection drops.
  bool _dark = false;

  /// A screen at the Mac still shows the work, though it was asked to be private.
  bool exposed = false;

  void darkTold(Map<String, dynamic> j) {
    final now = _dark && j['exposed'] == true;
    if (now == exposed) return;
    exposed = now;
    if (now) {
      showToast('Not private: another screen at the Mac still shows your work',
          timeout: const Duration(seconds: 6));
    }
    notifyListeners();
  }

  void setDark(bool v) {
    if (v == _dark) return;
    _dark = v;
    exposed = false;
    if (control == 'on') _ch.invokeMethod('dark', {'on': v});
  }

  void _sendSize() {
    final size = picture?.size ?? 'full';
    if (size == 'full' && !fastMode) return;
    _ch.invokeMethod('fast', {'on': size != 'full', 'size': size});
  }

  bool _send(Map<String, Object> event, {bool move = false}) {
    if (!move) _sentAt = now();
    _ch.invokeMethod('input', {'json': jsonEncode(event), 'move': move});
    return true;
  }

  bool get _open {
    final slow = _slowAt;
    return on &&
        !_held.containsValue(false) &&
        (slow == null || now().difference(slow) > _settle);
  }

  /// Two fingers apart or together, at the pointer: 0.1 is 10% bigger than just before.
  /// There is no usual way for it, so it's dropped when the lane isn't open.
  void pinch(double by) {
    if (_session != null && _open && by != 0) _send({'t': 'z', 'by': by});
  }

  void pinchEnded() {
    if (_session != null && control == 'on') _send({'t': 'z', 'end': true});
  }

  /// Whether this event takes the fast lane. A release goes the way its press went, and
  /// the lane opens only once nothing can still be waiting on the usual way.
  bool _carries(UuidValue session, {String? hold, bool down = false}) {
    if (session != _session) return false;
    final t = now();
    bool fast;
    if (hold != null && !down && _held.containsKey(hold)) {
      fast = _held.remove(hold)! && control == 'on';
    } else {
      fast = _open;
      if (hold != null && down) _held[hold] = fast;
    }
    if (!fast) _slowAt = t;
    return fast;
  }

  /// The usual way after all: what follows has to go there too.
  bool _refuse() {
    _slowAt = now();
    return false;
  }

  bool _option(String name) =>
      bind.sessionGetToggleOptionSync(sessionId: _session!, arg: name);

  List<String> _mods(
      {bool ctrl = false,
      bool alt = false,
      bool shift = false,
      bool command = false}) {
    if (ctrl != command && _option('allow_swap_key')) {
      (ctrl, command) = (command, ctrl);
    }
    return [
      if (ctrl) 'ctrl',
      if (alt) 'alt',
      if (shift) 'shift',
      if (command) 'cmd',
    ];
  }

  /// Each returns whether it took the event; if not, it goes the usual way.
  bool mouse(UuidValue session, String msg) {
    if (session != _session) return false;
    final m = jsonDecode(msg) as Map<String, dynamic>;
    // Only marks a mode, no input.
    if (m.containsKey('relative_mouse_mode')) return false;
    final type = m['type'] ?? '';
    final press = type == 'down' || type == 'up';
    if (!_carries(session,
        hold: press ? 'button ${m['buttons']}' : null, down: type == 'down')) {
      return false;
    }
    int n(String k) => int.tryParse('${m[k] ?? 0}') ?? 0;
    final mods = _mods(
        ctrl: m.containsKey('ctrl'),
        alt: m.containsKey('alt'),
        shift: m.containsKey('shift'),
        command: m.containsKey('command'));
    switch (type) {
      case '':
        final d = _display?.call();
        if (d == null ||
            d.width <= 0 ||
            d.height <= 0 ||
            !m.containsKey('x') ||
            !m.containsKey('y')) {
          return _refuse();
        }
        final x = n('x').toDouble(), y = n('y').toDouble();
        _forgetOldMoves();
        _moves.add((now(), Offset(x, y)));
        // As a part of the display, so it's right whatever size the screen has now.
        return _send({
          't': 'm',
          'x': (x - d.x) / d.width,
          'y': (y - d.y) / d.height,
          'ox': d.x,
          'oy': d.y,
        }, move: true);
      case 'down' || 'up':
        var button = m['buttons'];
        if (button == 'left' || button == 'right') {
          if (_option(kOptionSwapLeftRightMouse)) {
            button = button == 'left' ? 'right' : 'left';
          }
        }
        if (!const {'left', 'right', 'wheel', 'back', 'forward'}
            .contains(button)) {
          return _refuse();
        }
        return _send(
            {'t': 'b', 'b': button, 'd': type == 'down', 'm': mods});
      case 'wheel' || 'trackpad':
        final way =
            bind.sessionGetReverseMouseWheelSync(sessionId: session) == 'Y'
                ? -1
                : 1;
        return _send({
          't': 'w',
          'x': way * n('x'),
          'y': way * n('y'),
          'px': type == 'trackpad',
          'm': mods
        });
      case 'move_relative':
        return _send({'t': 'r', 'x': n('x'), 'y': n('y')});
    }
    return _refuse();
  }

  bool key(UuidValue session, String name,
      {bool down = false,
      bool press = true,
      bool alt = false,
      bool ctrl = false,
      bool shift = false,
      bool command = false}) {
    if (!_carries(session, hold: press ? null : 'key $name', down: down)) {
      return false;
    }
    final arrow = const {
      'VK_LEFT': 'left',
      'VK_RIGHT': 'right',
      'VK_UP': 'up',
      'VK_DOWN': 'down'
    }[name];
    if (arrow != null && ctrl && alt && command) {
      return press || down ? _send({'t': 'd', 'to': arrow}) : true;
    }
    var code = _codes[name];
    if (code == null) {
      if (!ctrl && !alt && !command) {
        // A typed character. Anything longer is a key this doesn't know.
        if (name.runes.length != 1) return _refuse();
        return press || down ? _send({'t': 's', 's': name}) : true;
      }
      final char = name.toLowerCase();
      code = _codes['VK_${char.toUpperCase()}'] ?? _marks[char];
      if (code == null) {
        code = _marks[_shifted[char]];
        shift = true;
      }
      if (code == null) return _refuse();
    }
    return _send({
      't': 'k',
      'c': code,
      'p': press ? 'press' : (down ? 'down' : 'up'),
      'm': _mods(ctrl: ctrl, alt: alt, shift: shift, command: command),
    });
  }

  bool text(UuidValue session, String value) {
    if (!_carries(session)) return false;
    final runes = value.runes.toList();
    for (var i = 0; i < runes.length; i += 1000) {
      _send({
        't': 's',
        's': String.fromCharCodes(runes.skip(i).take(1000)),
      });
    }
    return true;
  }

  /// RustDesk reporting a move of ours, late: following it would pull the pointer back.
  bool isOwnMove(double x, double y) {
    _forgetOldMoves();
    final i = _moves.indexWhere((e) => (e.$2 - Offset(x, y)).distance < 4);
    // They come back in order, so nothing from before this one is still due.
    if (i > 0) _moves.removeRange(0, i);
    return i >= 0;
  }

  void _forgetOldMoves() {
    final t = now();
    _moves.removeWhere((e) => t.difference(e.$1).inSeconds > 15);
  }

  /// Mac key codes (they name places on the keyboard, the same for every layout).
  static const _codes = {
    ...{'VK_A': 0, 'VK_S': 1, 'VK_D': 2, 'VK_F': 3, 'VK_H': 4, 'VK_G': 5},
    ...{'VK_Z': 6, 'VK_X': 7, 'VK_C': 8, 'VK_V': 9, 'VK_B': 11, 'VK_Q': 12},
    ...{'VK_W': 13, 'VK_E': 14, 'VK_R': 15, 'VK_Y': 16, 'VK_T': 17},
    ...{'VK_1': 18, 'VK_2': 19, 'VK_3': 20, 'VK_4': 21, 'VK_6': 22},
    ...{'VK_5': 23, 'VK_9': 25, 'VK_7': 26, 'VK_8': 28, 'VK_0': 29},
    ...{'VK_O': 31, 'VK_U': 32, 'VK_I': 34, 'VK_P': 35, 'VK_L': 37},
    ...{'VK_J': 38, 'VK_K': 40, 'VK_N': 45, 'VK_M': 46},
    ...{'VK_RETURN': 36, 'VK_ENTER': 36, 'VK_TAB': 48, 'VK_SPACE': 49},
    ...{'VK_BACK': 51, 'VK_ESCAPE': 53, 'VK_DELETE': 117, 'VK_HOME': 115},
    ...{'VK_END': 119, 'VK_PRIOR': 116, 'VK_NEXT': 121},
    ...{'VK_LEFT': 123, 'VK_RIGHT': 124, 'VK_DOWN': 125, 'VK_UP': 126},
    ...{'VK_F1': 122, 'VK_F2': 120, 'VK_F3': 99, 'VK_F4': 118, 'VK_F5': 96},
    ...{'VK_F6': 97, 'VK_F7': 98, 'VK_F8': 100, 'VK_F9': 101, 'VK_F10': 109},
    ...{'VK_F11': 103, 'VK_F12': 111},
  };
  static const _marks = {
    ...{'=': 24, '-': 27, ']': 30, '[': 33, "'": 39, ';': 41, r'\': 42},
    ...{',': 43, '/': 44, '.': 47, '`': 50, ' ': 49},
  };
  static const _shifted = {
    ...{'+': '=', '_': '-', '}': ']', '{': '[', '"': "'", ':': ';'},
    ...{'|': r'\', '<': ',', '?': '/', '>': '.', '~': '`'},
  };
}
