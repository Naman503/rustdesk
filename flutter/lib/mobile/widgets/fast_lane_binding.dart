import 'package:flutter_rust_bridge/flutter_rust_bridge.dart';
import 'package:flutter_hbb/generated_bridge.dart';
import 'package:flutter_hbb/mobile/widgets/fast_lane.dart';
import 'package:uuid/uuid.dart';

/// All input goes through these three calls. While the fast lane is on it takes them all,
/// so a key can't overtake the click before it.
class FastLaneBinding extends RustdeskImpl {
  FastLaneBinding(ExternalLibrary dylib) : super.raw(RustdeskPlatform(dylib));

  @override
  Future<void> sessionSendMouse(
          {required UuidValue sessionId, required String msg, dynamic hint}) =>
      FastLane.shared.mouse(sessionId, msg)
          ? Future.value()
          : super.sessionSendMouse(sessionId: sessionId, msg: msg, hint: hint);

  @override
  Future<void> sessionInputKey(
          {required UuidValue sessionId,
          required String name,
          required bool down,
          required bool press,
          required bool alt,
          required bool ctrl,
          required bool shift,
          required bool command,
          dynamic hint}) =>
      FastLane.shared.key(sessionId, name,
              down: down,
              press: press,
              alt: alt,
              ctrl: ctrl,
              shift: shift,
              command: command)
          ? Future.value()
          : super.sessionInputKey(
              sessionId: sessionId,
              name: name,
              down: down,
              press: press,
              alt: alt,
              ctrl: ctrl,
              shift: shift,
              command: command,
              hint: hint);

  @override
  Future<void> sessionInputString(
          {required UuidValue sessionId,
          required String value,
          dynamic hint}) =>
      FastLane.shared.text(sessionId, value)
          ? Future.value()
          : super.sessionInputString(
              sessionId: sessionId, value: value, hint: hint);
}
