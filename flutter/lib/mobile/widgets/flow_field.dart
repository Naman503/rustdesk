import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/models/platform_model.dart';

const _kOffOption = 'phone-flow-field-off';

/// Lets a floating dictation app (Wispr Flow) show its button while the keyboard is
/// closed: it needs a text field to write into, and FlowField.kt has an unseen one. What
/// is written there goes to `onText`.
class FlowField extends ChangeNotifier {
  static final FlowField shared = FlowField._();
  FlowField._() {
    _ch.setMethodCallHandler((call) async {
      if (call.method == 'text') onText?.call(call.arguments as String);
    });
  }

  static const _ch = MethodChannel('phone_flow');

  void Function(String text)? onText;
  bool _possible = false, _shown = false;

  bool get wanted => bind.mainGetLocalOption(key: _kOffOption) != 'Y';

  void setWanted(bool v) {
    bind.mainSetLocalOption(key: _kOffOption, value: v ? '' : 'Y');
    _apply();
    notifyListeners();
  }

  /// Whether text can go to the Mac now, and no other field wants the typing.
  void setPossible(bool v) {
    _possible = v;
    _apply();
  }

  void _apply() {
    final show = _possible && wanted;
    if (show == _shown) return;
    _shown = show;
    _ch.invokeMethod(show ? 'show' : 'hide').catchError((e) {
      debugPrint('Flow field: $e');
    });
  }
}
