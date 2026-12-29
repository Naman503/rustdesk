import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/mobile/widgets/dictation.dart';

/// Round see-through Delete, for putting something right without opening the keyboard: a
/// tap takes a letter; held, letters go one after another, and after a while whole words.
class EraseButton extends StatefulWidget {
  final void Function({required bool word}) onErase;
  const EraseButton({Key? key, required this.onErase}) : super(key: key);

  static const hold = Duration(milliseconds: 400);
  static const letter = Duration(milliseconds: 70);
  static const word = Duration(milliseconds: 220);

  /// This many letters while held, then words.
  static const letters = 20;

  @override
  State<EraseButton> createState() => _EraseButtonState();
}

class _EraseButtonState extends State<EraseButton> {
  Timer? _next;
  int? _finger;
  int _held = 0;
  bool get _words => _held > EraseButton.letters;

  void _start(PointerDownEvent e) {
    if (_finger != null) return;
    _held = 0;
    HapticFeedback.selectionClick();
    widget.onErase(word: false);
    _next = Timer(EraseButton.hold, _again);
    setState(() => _finger = e.pointer);
  }

  void _again() {
    _held++;
    if (_held == EraseButton.letters + 1) {
      // Felt, as from here on it takes much more.
      HapticFeedback.mediumImpact();
      setState(() {});
    }
    widget.onErase(word: _words);
    _next = Timer(_words ? EraseButton.word : EraseButton.letter, _again);
  }

  void _end(PointerEvent e) {
    if (e.pointer != _finger) return;
    _next?.cancel();
    setState(() {
      _finger = null;
      _held = 0;
    });
  }

  @override
  void dispose() {
    _next?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: 'Erase',
        excludeSemantics: true,
        onTap: () => widget.onErase(word: false),
        // The detector keeps the touch from the picture; the listener acts at once.
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {},
          child: Listener(
            onPointerDown: _start,
            onPointerUp: _end,
            onPointerCancel: _end,
            child: Container(
              width: MicButton.size,
              height: MicButton.size,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: _words
                    ? Colors.redAccent.withOpacity(0.6)
                    : _finger != null
                        ? Colors.white30
                        : Colors.black.withOpacity(0.45),
                border: Border.all(color: Colors.white38),
              ),
              child: const Icon(Icons.backspace_outlined,
                  size: 22, color: Colors.white),
            ),
          ),
        ),
      );
}
