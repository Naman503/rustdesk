import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/mobile/widgets/edge_scroll_strip.dart';
import 'package:flutter_hbb/models/model.dart';

/// Which of the Mac's desktops is showing, as Earshot tells it. Not known (without
/// Earshot): both ways stay open.
class MacDesktops extends ChangeNotifier {
  static final MacDesktops shared = MacDesktops._();
  MacDesktops._();

  int _at = 0, _count = 0;

  /// Where our own taps lead, until the Mac says it's there: a quick second tap at the
  /// end must find the button off already.
  int? _going;
  Timer? _giveUp;

  int get _place => _going ?? _at;
  bool get hasLeft => _count == 0 || _place > 0;
  bool get hasRight => _count == 0 || _place < _count - 1;

  void told(int at, int count) {
    _at = at;
    _count = count;
    if (_going == at || (_going ?? 0) >= count) _arrived();
    notifyListeners();
  }

  void unknown() => told(0, 0);

  void _arrived() {
    _going = null;
    _giveUp?.cancel();
    _giveUp = null;
  }

  void go(FFI ffi, {required bool right}) {
    if (!(right ? hasRight : hasLeft)) return;
    sendDesktopGestureKey(ffi, right ? 'VK_RIGHT' : 'VK_LEFT');
    if (_count == 0) return;
    _going = _place + (right ? 1 : -1);
    // The Mac may not have switched after all: then show where it really is.
    _giveUp?.cancel();
    _giveUp = Timer(const Duration(seconds: 3), () {
      _arrived();
      notifyListeners();
    });
    notifyListeners();
  }
}

/// Two see-through buttons at the bottom of the remote view: the desktop to the left and
/// to the right. One goes grey when there is no desktop that way.
class DesktopButtons extends StatelessWidget {
  final FFI ffi;
  const DesktopButtons({Key? key, required this.ffi}) : super(key: key);

  static const double button = 56;
  static const double width = button * 2 + 8;
  static const double height = 44;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: MacDesktops.shared,
        builder: (context, _) {
          final d = MacDesktops.shared;
          return Row(mainAxisSize: MainAxisSize.min, children: [
            _button(Icons.arrow_back, 'Desktop to the left', d.hasLeft,
                () => d.go(ffi, right: false)),
            const SizedBox(width: 8),
            _button(Icons.arrow_forward, 'Desktop to the right', d.hasRight,
                () => d.go(ffi, right: true)),
          ]);
        },
      );

  Widget _button(IconData icon, String label, bool on, VoidCallback go) =>
      Semantics(
        button: true,
        enabled: on,
        label: label,
        excludeSemantics: true,
        // Takes the touch when off too, or it would click the Mac underneath.
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            if (!on) return;
            HapticFeedback.selectionClick();
            go();
          },
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            width: button,
            height: height,
            decoration: BoxDecoration(
              color: Colors.black.withOpacity(on ? 0.45 : 0.18),
              borderRadius: BorderRadius.circular(height / 2),
              border: Border.all(color: on ? Colors.white38 : Colors.white12),
            ),
            child: Icon(icon,
                size: 24, color: on ? Colors.white : Colors.white24),
          ),
        ),
      );
}
