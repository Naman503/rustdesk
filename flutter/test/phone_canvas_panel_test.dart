import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'package:flutter_hbb/generated_bridge.dart';
import 'package:flutter_hbb/mobile/widgets/move_stick.dart';
import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uuid/uuid.dart';

class _Binding extends Fake implements RustdeskImpl {
  final options = <String, String>{};
  @override
  String mainGetLocalOption({required String key, dynamic hint}) =>
      options[key] ?? '';
  @override
  Future<void> mainSetLocalOption(
      {required String key, required String value, dynamic hint}) async {
    options[key] = value;
  }
}

class _Ffi extends Fake implements FFI {
  @override
  final UuidValue sessionId = const Uuid().v4obj();
  @override
  final FfiModel ffiModel = _Ffim();
  @override
  final CursorModel cursorModel = _Cursor();
  @override
  late CanvasModel canvasModel;
}

class _Ffim extends Fake implements FfiModel {
  @override
  Rect? rect = const Rect.fromLTWH(0, 0, 2000, 1000);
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

  test('the stick rests, starts slowly and ends fast', () {
    expect(MoveStick.speed(const Offset(3, 3)), Offset.zero);
    final a = MoveStick.speed(const Offset(12, 0)).dx;
    final b = MoveStick.speed(const Offset(24, 0)).dx;
    expect(a, inExclusiveRange(1, 200));
    expect(b, greaterThan(2 * a));
    expect(MoveStick.speed(const Offset(0, -90)).dy,
        closeTo(-MoveStick.fastest, 0.01));
  });

  group('move stick', () {
    late _Binding binding;
    final key = GlobalKey();
    // The scale at which the whole 2000x1000 picture shows.
    double whole() {
      final v = canvas.getSize();
      return min(v.width / 2000, v.height / 1000);
    }

    Finder icon(IconData i) => find.byIcon(i);

    Future<void> show(WidgetTester tester, double scale) async {
      binding = _Binding();
      platformFFI.setBindingForTesting(binding);
      await start(tester, 0);
      canvas.update(-400, -200, scale);
      ffi.canvasModel = canvas;
      await tester.pumpWidget(MaterialApp(
          debugShowCheckedModeBanner: false,
          home: RepaintBoundary(
              key: key,
              child: ColoredBox(
                  color: const Color(0xFFB0B4C0),
                  child: Stack(children: [
                    Positioned.fill(
                        right: 50, bottom: 8, child: MoveStick(ffi: ffi))
                  ])))));
    }

    testWidgets('is there only when zoomed in', (tester) async {
      await show(tester, 0.3);
      canvas.update(0, 0, whole());
      await tester.pump();
      expect(icon(Icons.open_with), findsNothing);
      canvas.update(0, 0, 1);
      await tester.pump();
      expect(icon(Icons.open_with), findsOneWidget);
    });

    testWidgets('moves the view where it is pushed, until let go',
        (tester) async {
      await show(tester, 1);
      final at = tester.getCenter(icon(Icons.open_with));
      final finger = await tester.startGesture(at);
      await finger.moveBy(const Offset(40, 0));
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(canvas.x, lessThan(-700));
      expect(canvas.y, -200);
      final dir = Platform.environment['PANEL_SHOT'];
      if (dir != null) {
        await tester.runAsync(() async {
          final b =
              key.currentContext!.findRenderObject() as RenderRepaintBoundary;
          final png = await (await b.toImage(pixelRatio: 1.3))
              .toByteData(format: ui.ImageByteFormat.png);
          await File('$dir/stick.png').writeAsBytes(png!.buffer.asUint8List());
        });
      }
      await finger.up();
      final x = canvas.x;
      await tester.pump(const Duration(milliseconds: 200));
      expect(canvas.x, x);
      // Never past the picture's edge.
      final again = await tester.startGesture(at);
      await again.moveBy(const Offset(40, 0));
      for (var i = 0; i < 200; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(canvas.x, closeTo(canvas.getSize().width - 48 - 2000, 0.01));
      await again.up();
    });

    testWidgets('double-tap shows it all, and again goes back',
        (tester) async {
      await show(tester, 1);
      Future<void> twice(IconData i) async {
        await tester.tap(icon(i));
        await tester.pump(const Duration(milliseconds: 80));
        await tester.tap(icon(i));
        await tester.pump();
      }

      await twice(Icons.open_with);
      expect(canvas.scale, closeTo(whole(), 1e-6));
      expect(canvas.zoomedIn, isFalse);
      await twice(Icons.zoom_in);
      expect(canvas.x, closeTo(-400, 0.01));
      expect(canvas.y, closeTo(-200, 0.01));
      expect(canvas.scale, closeTo(1, 1e-9));
      // Two slow taps are nothing.
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(icon(Icons.open_with));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(icon(Icons.open_with));
      await tester.pump(const Duration(milliseconds: 500));
      expect(canvas.scale, closeTo(1, 1e-9));
    });

    testWidgets('goes back only where that still makes sense', (tester) async {
      await show(tester, 1);
      final model = ffi.ffiModel as _Ffim, was = model.rect;
      addTearDown(() => model.rect = was);
      canvas.toggleWhole();
      expect(canvas.canZoomBack, isTrue);
      // The same screen at another size: the same place.
      model.rect = const Rect.fromLTWH(0, 0, 1000, 500);
      canvas.update(canvas.x, canvas.y, whole() * 2);
      expect(canvas.canZoomBack, isTrue);
      // Another display.
      model.rect = const Rect.fromLTWH(2000, 0, 2000, 1000);
      canvas.update(canvas.x, canvas.y, whole());
      expect(canvas.canZoomBack, isFalse);
      canvas.toggleWhole();
      expect(canvas.scale, whole());
    });

    testWidgets('may go away under a thumb', (tester) async {
      await show(tester, 1);
      final finger =
          await tester.startGesture(tester.getCenter(icon(Icons.open_with)));
      await finger.moveBy(const Offset(20, 0));
      await tester.pumpWidget(const SizedBox());
      await finger.moveBy(const Offset(20, 0));
      await finger.up();
      expect(tester.takeException(), isNull);
    });

    testWidgets('hold and drag places it, without moving the view',
        (tester) async {
      await show(tester, 1);
      final at = tester.getCenter(icon(Icons.open_with));
      final finger = await tester.startGesture(at);
      await tester.pump(const Duration(milliseconds: 600));
      await finger.moveBy(const Offset(200, -100));
      await tester.pump(const Duration(milliseconds: 100));
      await finger.up();
      await tester.pump();
      expect(tester.getCenter(icon(Icons.open_with)),
          offsetMoreOrLessEquals(at + const Offset(200, -100), epsilon: 0.5));
      expect(canvas.x, -400);
      expect(binding.options['phone-move-stick-at'], isNotEmpty);
    });
  });
}
