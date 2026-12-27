import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/mobile/widgets/desktop_pictures.dart';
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

  /// Since when it's on that one: just after, the picture here can still be another's.
  DateTime _since = DateTime.now();
  Timer? _giveUp;

  int get _place => _going ?? _at;
  bool get hasLeft => _count == 0 || _place > 0;
  bool get hasRight => _count == 0 || _place < _count - 1;

  void told(int at, int count) {
    if (at != _at || count != _count) _since = DateTime.now();
    _at = at;
    _count = count;
    DesktopPictures.shared.told(at, count);
    if (_going == at || (_going ?? 0) >= count) _arrived();
    notifyListeners();
  }

  void unknown() {
    _arrived();
    told(0, 0);
    DesktopPictures.shared.clear();
  }

  void _arrived() {
    _going = null;
    _giveUp?.cancel();
    _giveUp = null;
  }

  void go(FFI ffi, {required bool right}) {
    if (!(right ? hasRight : hasLeft)) return;
    if (!ffi.ffiModel.keyboard || ffi.ffiModel.viewOnly) return;
    sendDesktopGestureKey(ffi, right ? 'VK_RIGHT' : 'VK_LEFT');
    if (_count == 0) return;
    final to = _place + (right ? 1 : -1);
    DesktopPictures.shared.leave(ffi.imageModel.image, _at, to, _count,
        // The picture of a desktop we just came to can still be on its way.
        sure: _going == null &&
            (DesktopPictures.shared.seen == _at ||
                DateTime.now().difference(_since) >
                    const Duration(seconds: 4)));
    _going = to;
    // The Mac may not have switched after all: then show where it really is.
    _giveUp?.cancel();
    _giveUp = Timer(const Duration(seconds: 3), () {
      _arrived();
      notifyListeners();
    });
    notifyListeners();
  }
}

/// A see-through button on the remote view: to the desktop on the left or on the right.
/// Grey when there is none that way.
class DesktopButton extends StatelessWidget {
  final FFI ffi;
  final bool right;
  const DesktopButton({Key? key, required this.ffi, required this.right})
      : super(key: key);

  static const double width = 56;
  static const double height = 44;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: MacDesktops.shared,
        builder: (context, _) {
          final d = MacDesktops.shared;
          return right
              ? _button(Icons.arrow_forward, 'Desktop to the right', d.hasRight,
                  () => d.go(ffi, right: true))
              : _button(Icons.arrow_back, 'Desktop to the left', d.hasLeft,
                  () => d.go(ffi, right: false));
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
            width: width,
            height: height,
            decoration: BoxDecoration(
              color: Colors.black.withOpacity(on ? 0.45 : 0.18),
              borderRadius: BorderRadius.circular(height / 2),
              border: Border.all(color: on ? Colors.white38 : Colors.white12),
            ),
            child:
                Icon(icon, size: 24, color: on ? Colors.white : Colors.white24),
          ),
        ),
      );
}
