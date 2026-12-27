import 'dart:ui';

import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uuid/uuid.dart';

class _Ffi extends Fake implements FFI {
  @override
  final UuidValue sessionId = const Uuid().v4obj();
  @override
  final FfiModel ffiModel = _Ffim();
  @override
  final CursorModel cursorModel = _Cursor();
}

class _Ffim extends Fake implements FfiModel {
  @override
  Rect? get rect => const Rect.fromLTWH(0, 0, 2000, 1000);
}

class _Cursor extends Fake implements CursorModel {
  @override
  Rect? get keyHelpToolsRectToAdjustCanvas => null;
}

void main() {
  const panel = 124.0;
  final ffi = _Ffi();
  late CanvasModel canvas;

  Future<void> settle(WidgetTester tester) =>
      tester.pump(const Duration(milliseconds: 400));

  Future<void> start(WidgetTester tester, double x) async {
    tester.view.physicalSize = const Size(970, 436);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    canvas = CanvasModel(WeakReference(ffi))..update(x, 0, 1);
  }

  testWidgets('the picture moves over when the panel opens, and back',
      (tester) async {
    await start(tester, 0);
    canvas.setMobileLeftInset(panel);
    await settle(tester);
    expect(canvas.x, closeTo(panel, 0.01));
    canvas.setMobileLeftInset(0);
    await settle(tester);
    expect(canvas.x, closeTo(0, 0.01));
  });

  testWidgets('a corner let go under the panel comes out, further in stays',
      (tester) async {
    await start(tester, 0);
    canvas.setMobileLeftInset(panel);
    await settle(tester);
    for (final (from, to) in [(20.0, panel), (-30.0, panel), (-300.0, -300.0)]) {
      canvas.update(from, 0, 1);
      canvas.settleBesidePanel();
      await settle(tester);
      expect(canvas.x, closeTo(to, 0.01));
    }
  });
}
