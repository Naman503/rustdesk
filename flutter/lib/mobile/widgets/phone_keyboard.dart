import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/mobile/widgets/dictation.dart';
import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_hbb/models/platform_model.dart';

const _kPlaceOption = 'phone-keyboard-place';
const _kSeeThroughOption = 'phone-keyboard-see-through';
const _kFloatOption = 'phone-keyboard-float-at';

enum KeyboardPlace { bottom, floating, split }

enum _Mod { off, once, locked }

enum _Layer { letters, symbols, moreSymbols }

/// See-through Mac keyboard drawn by the app itself: Android lets no app move or fade the
/// phone's own keyboard. It fills its parent; touches beside the keys pass through.
class PhoneKeyboard extends StatefulWidget {
  final FFI ffi;
  final VoidCallback onClose;

  /// Switch to the phone's own keyboard (swipe typing, suggestions, other languages).
  final VoidCallback onPhoneKeyboard;

  /// The place changed, so what is around the keyboard may need to move.
  final VoidCallback onPlaceChanged;
  final void Function(String text) onDictated;

  const PhoneKeyboard({
    Key? key,
    required this.ffi,
    required this.onClose,
    required this.onPhoneKeyboard,
    required this.onPlaceChanged,
    required this.onDictated,
  }) : super(key: key);

  static const double _gap = 4, _pad = 6;
  static const int _rows = 5;

  static KeyboardPlace get place {
    final saved = bind.mainGetLocalOption(key: _kPlaceOption);
    return KeyboardPlace.values.firstWhere((p) => p.name == saved,
        orElse: () => KeyboardPlace.bottom);
  }

  static double _keyHeight(Size area) =>
      area.height > area.width ? 44 : min(36, area.height * 0.085);

  /// How much of the bottom of `area` the keyboard covers.
  static double coveredHeight(Size area) => place == KeyboardPlace.floating
      ? 0
      : _rows * _keyHeight(area) + (_rows - 1) * _gap + 2 * _pad;

  @override
  State<PhoneKeyboard> createState() => _PhoneKeyboardState();
}

class _PhoneKeyboardState extends State<PhoneKeyboard> {
  late KeyboardPlace _place = PhoneKeyboard.place;
  late double _seeThrough =
      (double.tryParse(bind.mainGetLocalOption(key: _kSeeThroughOption)) ?? 0.5)
          .clamp(0.0, 0.9);
  late Offset _floatAt = _savedFloat();
  _Layer _layer = _Layer.letters;
  bool _tuning = false;
  final _mods = {for (final m in _modKeys.keys) m: _Mod.off};

  static const _modKeys = {'⇧': 'shift', '⌃': 'ctrl', '⌥': 'alt', '⌘': 'cmd'};

  static const _named = {
    'esc': 'VK_ESCAPE',
    'tab': 'VK_TAB',
    'space': 'VK_SPACE',
    '⌫': 'VK_BACK',
    '⏎': 'VK_RETURN',
    '←': 'VK_LEFT',
    '↑': 'VK_UP',
    '↓': 'VK_DOWN',
    '→': 'VK_RIGHT',
  };
  static const _repeating = {'⌫', '←', '↑', '↓', '→', 'space'};

  static const _labels = {
    '⇧': 'Shift',
    '⌃': 'Control',
    '⌥': 'Option',
    '⌘': 'Command',
    '⌫': 'Delete',
    '⏎': 'Return',
    '←': 'Left',
    '↑': 'Up',
    '↓': 'Down',
    '→': 'Right',
    'mic': 'Dictate',
    'tune': 'Keyboard settings',
    'hide': 'Hide keyboard',
  };

  /// Each row as its left and right half, for the split keyboard.
  static const _top = (
    ['esc', 'tab', '⌃', '⌥', '⌘'],
    ['←', '↑', '↓', '→', 'mic', 'tune', 'hide']
  );
  static const _layers = {
    _Layer.letters: [
      (['q', 'w', 'e', 'r', 't'], ['y', 'u', 'i', 'o', 'p']),
      (['a', 's', 'd', 'f', 'g'], ['h', 'j', 'k', 'l', "'"]),
      (['⇧', 'z', 'x', 'c', 'v'], ['b', 'n', 'm', '?', '⌫']),
      (['?123', ',', 'space'], ['space', '.', '⏎']),
    ],
    _Layer.symbols: [
      (['1', '2', '3', '4', '5'], ['6', '7', '8', '9', '0']),
      (['@', '#', r'$', '%', '&'], ['*', '-', '_', '+', '=']),
      (['#+=', '(', ')', '/', ':'], [';', '"', "'", '!', '⌫']),
      (['abc', ',', 'space'], ['space', '.', '⏎']),
    ],
    _Layer.moreSymbols: [
      (['1', '2', '3', '4', '5'], ['6', '7', '8', '9', '0']),
      (['[', ']', '{', '}', '<'], ['>', r'\', '|', '~', '`']),
      (['?123', '^', '€', '£', '₹'], ['°', '–', '…', '?', '⌫']),
      (['abc', ',', 'space'], ['space', '.', '⏎']),
    ],
  };

  static Offset _savedFloat() {
    final v = bind
        .mainGetLocalOption(key: _kFloatOption)
        .split(',')
        .map(double.tryParse)
        .toList();
    return v.length == 2 && v[0] != null && v[1] != null
        ? Offset(v[0]!.clamp(0.0, 1.0), v[1]!.clamp(0.0, 1.0))
        : const Offset(0.5, 0.9);
  }

  bool _on(String mod) => _mods[mod] != _Mod.off;

  void _press(String key) {
    HapticFeedback.selectionClick();
    switch (key) {
      case 'hide':
        widget.onClose();
        return;
      case 'mic':
        PhoneDictation.shared.toggle(widget.onDictated);
        return;
      case 'tune':
        setState(() => _tuning = !_tuning);
        return;
      case 'abc':
        setState(() => _layer = _Layer.letters);
        return;
      case '?123':
        setState(() => _layer = _Layer.symbols);
        return;
      case '#+=':
        setState(() => _layer = _Layer.moreSymbols);
        return;
    }
    if (_modKeys.containsKey(key)) {
      setState(() => _mods[key] =
          _Mod.values[(_mods[key]!.index + 1) % _Mod.values.length]);
      return;
    }
    _send(key);
    if (_mods.values.contains(_Mod.once)) {
      setState(() => _mods
          .updateAll((_, state) => state == _Mod.once ? _Mod.off : state));
    }
  }

  void _send(String key) {
    if (!widget.ffi.ffiModel.keyboard) return;
    final shift = _on('⇧'), ctrl = _on('⌃'), alt = _on('⌥'), cmd = _on('⌘');
    final shortcut = ctrl || alt || cmd;
    var name = _named[key];
    var sendShift = shift;
    if (name == null) {
      if (shortcut && RegExp(r'^[a-z0-9]$').hasMatch(key)) {
        name = 'VK_${key.toUpperCase()}';
      } else {
        // A typed character already carries its case.
        name = shift ? key.toUpperCase() : key;
        sendShift = shortcut && shift;
      }
    }
    bind.sessionInputKey(
        sessionId: widget.ffi.sessionId,
        name: name,
        down: false,
        press: true,
        alt: alt,
        ctrl: ctrl,
        shift: sendShift,
        command: cmd);
  }

  void _setPlace(KeyboardPlace p) {
    setState(() => _place = p);
    bind.mainSetLocalOption(key: _kPlaceOption, value: p.name);
    widget.onPlaceChanged();
  }

  static int _flex(String key) => switch (key) {
        'space' => 8,
        '⇧' || '⌫' || '⏎' || '?123' || 'abc' || '#+=' => 3,
        _ => 2,
      };

  Widget _row(List<String> keys, double height) => SizedBox(
        height: height,
        child: Row(children: [
          for (final (i, key) in keys.indexed) ...[
            if (i > 0) const SizedBox(width: PhoneKeyboard._gap),
            Expanded(flex: _flex(key), child: _key(key)),
          ],
        ]),
      );

  Widget _key(String key) {
    final mod = _mods[key];
    final active = (mod != null && mod != _Mod.off) || (key == 'tune' && _tuning);
    Widget button(Widget face, {bool lit = false}) => _Key(
          // The same widget must not go on repeating as another key.
          key: ValueKey('$_layer$key'),
          label: _labels[key] ?? key,
          color: lit
              ? const Color(0xFF378ADD)
              : Color.fromRGBO(90, 90, 90, max(0.25, 1 - _seeThrough)),
          repeats: _repeating.contains(key),
          onPress: () => _press(key),
          child: face,
        );
    // Icons, not characters: not every font has these symbols.
    final icon = switch (key) {
      'tune' => Icons.tune,
      'hide' => Icons.keyboard_hide,
      '⌥' => Icons.keyboard_option_key,
      '⌘' => Icons.keyboard_command_key,
      '⌫' => Icons.backspace_outlined,
      '⏎' => Icons.keyboard_return,
      '←' => Icons.arrow_back,
      '↑' => Icons.arrow_upward,
      '↓' => Icons.arrow_downward,
      '→' => Icons.arrow_forward,
      _ => null,
    };
    if (key == 'mic') {
      return AnimatedBuilder(
        animation: PhoneDictation.shared,
        builder: (context, _) {
          final on = PhoneDictation.shared.on;
          return button(
              Icon(on ? Icons.stop : Icons.mic,
                  size: 18, color: on ? Colors.redAccent : Colors.white));
        },
      );
    }
    final letter = _layer == _Layer.letters && key.length == 1 && mod == null;
    final text = switch (key) {
      '⇧' => 'shift',
      '⌃' => 'ctrl',
      _ => letter && _on('⇧') ? key.toUpperCase() : key,
    };
    const shadows = [Shadow(color: Colors.black, blurRadius: 4)];
    return button(
      Column(mainAxisSize: MainAxisSize.min, children: [
        if (icon != null)
          Icon(icon, size: 18, color: Colors.white, shadows: shadows)
        else
          Text(
            text,
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.visible,
            textScaler: TextScaler.noScaling,
            style: TextStyle(
                fontSize: text.length == 1 ? 17 : 12,
                color: Colors.white,
                shadows: shadows),
          ),
        // A line under a modifier that stays on.
        if (mod == _Mod.locked)
          Container(width: 14, height: 2, color: Colors.white),
      ]),
      lit: active,
    );
  }

  /// `half`: 0 the whole keyboard, 1 the left half, 2 the right half.
  Widget _keys(int half, double keyHeight) {
    List<String> pick((List<String>, List<String>) row) => switch (half) {
          1 => row.$1,
          2 => row.$2,
          // The halves have a space bar each; together they need one.
          _ => [...row.$1, ...row.$2.where((k) => k != 'space')],
        };
    final rows = [_top, ..._layers[_layer]!];
    return Container(
      padding: const EdgeInsets.all(PhoneKeyboard._pad),
      decoration: BoxDecoration(
        color: Color.fromRGBO(20, 20, 20, (1 - _seeThrough) * 0.95),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        for (final (i, row) in rows.indexed) ...[
          if (i > 0) const SizedBox(height: PhoneKeyboard._gap),
          _row(pick(row), keyHeight),
        ],
      ]),
    );
  }

  Widget _tuner(bool canSplit) {
    Widget choice(KeyboardPlace p, String label) => Padding(
          padding: const EdgeInsets.only(right: 4),
          child: _TextButton(
              label: label, lit: _place == p, onTap: () => _setPlace(p)),
        );
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: Colors.black.withOpacity(0.8),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: [
        choice(KeyboardPlace.bottom, 'Bottom'),
        choice(KeyboardPlace.floating, 'Floating'),
        if (canSplit) choice(KeyboardPlace.split, 'Split'),
        const Icon(Icons.opacity, size: 16, color: Colors.white70),
        SizedBox(
          width: 130,
          height: 36,
          child: Slider(
            value: _seeThrough,
            max: 0.9,
            activeColor: Colors.white,
            inactiveColor: Colors.white30,
            semanticFormatterCallback: (v) =>
                '${(v * 100).round()} percent see-through',
            onChanged: (v) => setState(() => _seeThrough = v),
            onChangeEnd: (v) => bind.mainSetLocalOption(
                key: _kSeeThroughOption, value: v.toStringAsFixed(2)),
          ),
        ),
        _TextButton(label: 'Phone keyboard', onTap: widget.onPhoneKeyboard),
      ]),
    );
  }

  Widget _floating(Size area, double keyHeight) {
    final width = min(500.0, area.width - 16);
    final height = 24 +
        PhoneKeyboard._rows * keyHeight +
        (PhoneKeyboard._rows - 1) * PhoneKeyboard._gap +
        2 * PhoneKeyboard._pad +
        (_tuning ? 50 : 0);
    final free = Size(
        max(1, area.width - width), max(1, area.height - height));
    return Positioned(
      left: _floatAt.dx * free.width,
      top: _floatAt.dy * free.height,
      width: width,
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onPanUpdate: (d) => setState(() => _floatAt = Offset(
              (_floatAt.dx + d.delta.dx / free.width).clamp(0.0, 1.0),
              (_floatAt.dy + d.delta.dy / free.height).clamp(0.0, 1.0))),
          onPanEnd: (_) => bind.mainSetLocalOption(
              key: _kFloatOption,
              value: '${_floatAt.dx.toStringAsFixed(3)},'
                  '${_floatAt.dy.toStringAsFixed(3)}'),
          child: Semantics(
            label: 'Move keyboard',
            child: SizedBox(
              height: 24,
              child: Center(
                child: Container(
                  width: 72,
                  height: 8,
                  decoration: BoxDecoration(
                    color: Colors.white70,
                    borderRadius: BorderRadius.circular(4),
                    border: Border.all(color: Colors.black38),
                  ),
                ),
              ),
            ),
          ),
        ),
        if (_tuning) _tuner(true),
        _keys(0, keyHeight),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      type: MaterialType.transparency,
      child: LayoutBuilder(builder: (context, box) {
        final area = box.biggest;
        final keyHeight = PhoneKeyboard._keyHeight(area);
        final canSplit = area.width >= 600;
        if (_place == KeyboardPlace.floating) {
          return Stack(children: [_floating(area, keyHeight)]);
        }
        final tuner = _tuning ? _tuner(canSplit) : const SizedBox.shrink();
        if (_place == KeyboardPlace.split && canSplit) {
          final half = min(330.0, area.width * 0.36);
          return Stack(children: [
            Positioned(
              left: 0,
              bottom: 0,
              width: half,
              child: _keys(1, keyHeight),
            ),
            Positioned(
              right: 0,
              bottom: 0,
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    tuner,
                    SizedBox(width: half, child: _keys(2, keyHeight)),
                  ]),
            ),
          ]);
        }
        return Stack(children: [
          Align(
            alignment: Alignment.bottomCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 820),
              child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [tuner, _keys(0, keyHeight)]),
            ),
          ),
        ]);
      }),
    );
  }
}

/// Sends on touch-down, like a real key, and repeats while held if asked to.
class _Key extends StatefulWidget {
  final String label;
  final Color color;
  final bool repeats;
  final VoidCallback onPress;
  final Widget child;

  const _Key({
    Key? key,
    required this.label,
    required this.color,
    required this.repeats,
    required this.onPress,
    required this.child,
  }) : super(key: key);

  @override
  State<_Key> createState() => _KeyState();
}

class _KeyState extends State<_Key> {
  bool _down = false;
  Timer? _repeat;

  void _start() {
    setState(() => _down = true);
    if (widget.repeats) {
      _repeat = Timer(const Duration(milliseconds: 400), () {
        _repeat = Timer.periodic(
            const Duration(milliseconds: 70), (_) => widget.onPress());
      });
    }
    widget.onPress();
  }

  void _end() {
    _repeat?.cancel();
    if (mounted) setState(() => _down = false);
  }

  @override
  void dispose() {
    _repeat?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: widget.label,
        excludeSemantics: true,
        onTap: widget.onPress,
        child: Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: (_) => _start(),
          onPointerUp: (_) => _end(),
          onPointerCancel: (_) => _end(),
          child: Container(
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: _down ? Colors.white.withOpacity(0.5) : widget.color,
              borderRadius: BorderRadius.circular(7),
            ),
            child: widget.child,
          ),
        ),
      );
}

class _TextButton extends StatelessWidget {
  final String label;
  final bool lit;
  final VoidCallback onTap;
  const _TextButton(
      {Key? key, required this.label, required this.onTap, this.lit = false})
      : super(key: key);

  @override
  Widget build(BuildContext context) => TextButton(
        onPressed: onTap,
        style: TextButton.styleFrom(
          backgroundColor: lit ? const Color(0xFF378ADD) : Colors.white12,
          foregroundColor: Colors.white,
          minimumSize: const Size(0, 34),
          padding: const EdgeInsets.symmetric(horizontal: 10),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          textStyle: const TextStyle(fontSize: 12),
        ),
        child: Text(label, textScaler: TextScaler.noScaling),
      );
}
