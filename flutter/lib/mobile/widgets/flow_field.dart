import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/mobile/widgets/dictation.dart';

/// Speaking through Wispr Flow without seeing a keyboard: `toggle` brings up its floating
/// button (FlowField.kt says how), and what it writes goes to `onText`.
class FlowField extends ChangeNotifier {
  static final FlowField shared = FlowField._();
  FlowField._() {
    _ch.setMethodCallHandler((call) async {
      if (call.method == 'text') onText?.call(call.arguments as String);
      if (call.method == 'state') {
        state = call.arguments as String;
        notifyListeners();
      }
    });
  }

  static const _ch = MethodChannel('phone_flow');

  void Function(String text)? onText;

  /// Wispr Flow is on this phone.
  bool available = false;

  /// idle, armed (its button is there to be tapped), speaking or writing.
  String state = 'idle';
  bool get on => state != 'idle';
  bool _possible = false;

  /// At the start of a session.
  Future<void> look() async {
    try {
      available = await _ch.invokeMethod<bool>('available') == true;
    } catch (e) {
      available = false;
    }
    notifyListeners();
  }

  /// Whether text can go to the Mac now, and no other field wants the typing.
  void setPossible(bool v) {
    if (_possible && !v && on) _ch.invokeMethod('stop');
    _possible = v;
  }

  Future<void> toggle() async {
    // While its text is still to come, or after a cancel: once more.
    if (on && state != 'writing') {
      await _ch.invokeMethod('stop');
      return;
    }
    if (!_possible) return;
    PhoneDictation.shared.cancel();
    if (await _ch.invokeMethod<bool>('start') != true) {
      showToast('Wispr Flow is not on this phone');
    }
  }
}
