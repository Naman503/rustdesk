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

  Future<void> stop() async => _ch.invokeMethod('stop');

  Future<void> toggle() async {
    // While its text is still to come, or after a cancel: once more.
    if (on && state != 'writing') {
      await stop();
      return;
    }
    if (!_possible) return;
    PhoneDictation.shared.cancel();
    final wrong = await _ch.invokeMethod<String>('start');
    if (wrong == 'off') {
      showToast(
          'Wispr Flow is off: turn it on in the phone\'s Settings → Accessibility',
          timeout: const Duration(seconds: 5));
    } else if (wrong != null) {
      showToast('Wispr Flow is not on this phone');
    }
  }
}

/// Round see-through button that brings up Wispr Flow's own; lit while that is there.
class FlowButton extends StatelessWidget {
  const FlowButton({Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: FlowField.shared,
        builder: (context, _) {
          final on = FlowField.shared.on;
          return Semantics(
            button: true,
            label: on ? 'Stop Wispr Flow' : 'Speak with Wispr Flow',
            excludeSemantics: true,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                HapticFeedback.selectionClick();
                FlowField.shared.toggle();
              },
              child: Container(
                width: MicButton.size,
                height: MicButton.size,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.black.withOpacity(0.45),
                  border: Border.all(
                      color: on ? const Color(0xFFB2FF59) : Colors.white38),
                ),
                child:
                    const Icon(Icons.graphic_eq, size: 26, color: Colors.white),
              ),
            ),
          );
        },
      );
}
