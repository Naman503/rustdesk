import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/mobile/widgets/flow_field.dart';
import 'package:flutter_hbb/consts.dart';

/// Speech to text with the phone's own speech service (Dictation.kt). Each finished
/// sentence goes to the `onText` given to [toggle].
class PhoneDictation extends ChangeNotifier {
  static final PhoneDictation shared = PhoneDictation._();
  PhoneDictation._() {
    _ch.setMethodCallHandler(_onCall);
  }

  static const _ch = MethodChannel('phone_dictation');

  bool on = false;
  bool ready = false;

  /// What is being said, not typed yet.
  String partial = '';

  /// How loud the voice is, 0 to 1.
  double level = 0;
  void Function(String text)? _onText;
  VoidCallback? _afterwards;

  /// Goes up with every cancel, so a start still waiting for the permission is dropped.
  int _cancels = 0;

  Future<void> toggle(void Function(String text) onText) async {
    if (on) {
      ready = false;
      notifyListeners();
      await _ch.invokeMethod('stop');
      return;
    }
    final cancels = _cancels;
    if (!await AndroidPermissionManager.check(kRecordAudio) &&
        !await AndroidPermissionManager.request(kRecordAudio)) {
      showToast('Dictation needs the microphone permission');
      return;
    }
    if (on || cancels != _cancels) return;
    _onText = onText;
    on = true;
    notifyListeners();
    if (await _ch.invokeMethod<bool>('start') != true) {
      _reset();
      showToast('This phone has no speech service');
    }
  }

  /// Does `action` now, or, while dictating, once the last words are typed.
  void finishThen(VoidCallback action) {
    if (!on) {
      action();
      return;
    }
    final stopping = _afterwards != null;
    _afterwards = action;
    ready = false;
    notifyListeners();
    if (!stopping) _ch.invokeMethod('stop');
  }

  /// Stops at once and drops what was not typed yet.
  void cancel() {
    _cancels++;
    _afterwards = null;
    if (!on) return;
    _onText = null;
    _ch.invokeMethod('cancel');
  }

  void _reset() {
    on = false;
    ready = false;
    partial = '';
    level = 0;
    notifyListeners();
  }

  Future<dynamic> _onCall(MethodCall call) async {
    switch (call.method) {
      case 'ready':
        ready = true;
      case 'partial':
        partial = call.arguments as String;
      case 'level':
        // Android gives about -2 (silence) to 10 (loud).
        level = (((call.arguments as double) + 2) / 12).clamp(0.0, 1.0);
      case 'text':
        partial = '';
        _onText?.call(call.arguments as String);
      case 'stopped':
        _reset();
        final afterwards = _afterwards;
        _afterwards = null;
        afterwards?.call();
        return;
      case 'error':
        final offline = call.arguments == 1 || call.arguments == 2;
        showToast(offline
            ? 'Dictation needs an internet connection'
            : 'Dictation stopped (speech service error ${call.arguments})');
        return;
    }
    notifyListeners();
  }
}

/// Round see-through mic: tap to talk, tap again to stop. With Wispr Flow on the phone a
/// tap brings up its button instead, as it hears better; held, it's the phone's own.
class MicButton extends StatelessWidget {
  final void Function(String text) onText;
  const MicButton({Key? key, required this.onText}) : super(key: key);

  static const double size = 52;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: Listenable.merge([PhoneDictation.shared, FlowField.shared]),
        builder: (context, _) {
          final d = PhoneDictation.shared, flow = FlowField.shared;
          final useFlow = flow.available && !d.on;
          return Semantics(
            button: true,
            label: d.on || (useFlow && flow.on) ? 'Stop dictation' : 'Dictate',
            excludeSemantics: true,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                HapticFeedback.selectionClick();
                useFlow ? flow.toggle() : d.toggle(onText);
              },
              onLongPress: !useFlow
                  ? null
                  : () async {
                      if (flow.on) await flow.toggle();
                      d.toggle(onText);
                    },
              child: Container(
                width: size,
                height: size,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: d.on
                      ? Colors.redAccent.withOpacity(0.55 + 0.45 * d.level)
                      : Colors.black.withOpacity(0.45),
                  border: Border.all(
                      color: useFlow && flow.on
                          ? const Color(0xFFB2FF59)
                          : Colors.white38, width: 1 + 3 * d.level),
                ),
                child: Icon(
                    d.on
                        ? Icons.stop
                        : useFlow
                            ? Icons.graphic_eq
                            : Icons.mic,
                    size: 26, color: Colors.white),
              ),
            ),
          );
        },
      );
}

/// Round see-through Enter: sends a chat message right after dictating it.
class EnterButton extends StatelessWidget {
  final VoidCallback onEnter;
  const EnterButton({Key? key, required this.onEnter}) : super(key: key);

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: 'Enter',
        excludeSemantics: true,
        child: Material(
          color: Colors.black.withOpacity(0.45),
          shape: const CircleBorder(side: BorderSide(color: Colors.white38)),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () {
              HapticFeedback.selectionClick();
              PhoneDictation.shared.finishThen(onEnter);
            },
            child: const SizedBox(
              width: MicButton.size,
              height: MicButton.size,
              child:
                  Icon(Icons.keyboard_return, size: 24, color: Colors.white),
            ),
          ),
        ),
      );
}

/// What is being heard, shown while dictating.
class DictationBubble extends StatelessWidget {
  const DictationBubble({Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) => IgnorePointer(
        child: AnimatedBuilder(
          animation: PhoneDictation.shared,
          builder: (context, _) {
            final d = PhoneDictation.shared;
            if (!d.on) return const SizedBox.shrink();
            return Container(
              constraints: const BoxConstraints(maxWidth: 420),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              decoration: BoxDecoration(
                color: Colors.black.withOpacity(0.7),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Text(
                d.partial.isNotEmpty
                    ? d.partial
                    : (d.ready ? 'Listening…' : 'One moment…'),
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    fontSize: 14,
                    color: Colors.white,
                    decoration: TextDecoration.none),
              ),
            );
          },
        ),
      );
}
