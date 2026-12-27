import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'package:flutter_hbb/generated_bridge.dart';
import 'package:flutter_hbb/mobile/widgets/move_stick.dart';
import 'package:flutter_hbb/mobile/widgets/panel_actions.dart';
import 'package:flutter_hbb/mobile/widgets/pointer_speed.dart';
import 'package:flutter_hbb/mobile/widgets/screen_items.dart';
import 'package:flutter_hbb/mobile/widgets/screen_layer.dart';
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
  String mainGetBuildinOption({required String key, dynamic hint}) => '';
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
  bool get keyboard => false;
  @override
  bool get viewOnly => false;
  @override
  bool get touchMode => false;
  @override
  final PeerInfo pi = PeerInfo();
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

  group('mouse speed', () {
    double gain(Map<String, String> options, double pixelsASecond) {
      final b = _Binding()..options.addAll(options);
      platformFFI.setBindingForTesting(b);
      final p = PointerSpeed()..start();
      final by = Offset(pixelsASecond * 0.008, 0);
      var went = Offset.zero;
      for (var i = 0; i < 40; i++) {
        went = p.apply(by, Duration(milliseconds: 8 * i));
      }
      return went.dx / by.dx;
    }

    test('slow slides are fine, quick ones go further', () {
      expect(gain({}, 50), closeTo(1.05, 0.01));
      expect(gain({}, 1500), closeTo(3.3, 0.05));
      expect(gain({}, 500), inExclusiveRange(1.3, 2.5));
    });

    test('is what was set, whatever was saved', () {
      expect(gain({'phone-pointer-speed': '3.00'}, 50), closeTo(2.1, 0.01));
      const steady = {'phone-pointer-steady': 'Y'};
      expect(gain({...steady, 'phone-pointer-speed': '2'}, 50), 2);
      expect(gain({...steady, 'phone-pointer-speed': '2'}, 1500), 2);
      expect(gain({...steady, 'phone-pointer-speed': '99'}, 50), 4);
      expect(gain({...steady, 'phone-pointer-speed': 'NaN'}, 50),
          closeTo(1.5, 1e-9));
    });
  });

  group('move stick', () {
    late _Binding binding;
    late PanelActions actions;
    final key = GlobalKey();
    // The scale at which the whole 2000x1000 picture shows.
    double whole() {
      final v = canvas.getSize();
      return min(v.width / 2000, v.height / 1000);
    }

    final knob = find.byKey(const Key('stick-knob'));
    final grip = find.byKey(const Key('stick-grip'));

    Future<void> save(WidgetTester tester, String name) async {
      final dir = Platform.environment['PANEL_SHOT'];
      if (dir != null) {
        await tester.runAsync(() async {
          final b =
              key.currentContext!.findRenderObject() as RenderRepaintBoundary;
          final png = await (await b.toImage(pixelRatio: 1.3))
              .toByteData(format: ui.ImageByteFormat.png);
          await File('$dir/$name.png').writeAsBytes(png!.buffer.asUint8List());
        });
      }
    }

    Future<void> show(WidgetTester tester, double scale) async {
      binding = _Binding();
      platformFFI.setBindingForTesting(binding);
      await start(tester, 0);
      canvas.update(-400, -200, scale);
      ffi.canvasModel = canvas;
      ScreenItems.shared.hold(upright: false, again: true);
      void nop() {}
      actions = PanelActions(
          ffi: ffi,
          onDisconnect: nop,
          onKeyboard: nop,
          onDisplay: nop,
          onToggleTouchMode: nop,
          onGestures: nop,
          onChat: nop,
          onMore: nop)
        ..setOpen(false);
      await tester.pumpWidget(MaterialApp(
          debugShowCheckedModeBanner: false,
          home: RepaintBoundary(
              key: key,
              child: ColoredBox(
                  color: Colors.white,
                  child: Stack(children: [
                    const Positioned(
                        left: 870,
                        top: 0,
                        bottom: 0,
                        right: 0,
                        child: ColoredBox(color: Color(0xFF202020))),
                    Positioned.fill(
                        child: ScreenLayer(
                            actions: actions,
                            onDictated: (_) {},
                            onEnter: () {}))
                  ])))));
    }

    testWidgets('is there only when zoomed in', (tester) async {
      await show(tester, 0.3);
      canvas.update(0, 0, whole());
      await tester.pump();
      expect(knob, findsNothing);
      canvas.update(0, 0, 1);
      await tester.pump();
      expect(knob, findsOneWidget);
    });

    testWidgets('moves the view where it is pushed, until let go',
        (tester) async {
      await show(tester, 1);
      final at = tester.getCenter(knob);
      final finger = await tester.startGesture(at);
      await finger.moveBy(const Offset(40, 0));
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(canvas.x, lessThan(-700));
      expect(canvas.y, -200);
      await save(tester, 'stick');
      await finger.up();
      final x = canvas.x;
      await tester.pump(const Duration(milliseconds: 200));
      await save(tester, 'stick-rest');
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
      Future<void> twice() async {
        await tester.tap(knob);
        await tester.pump(const Duration(milliseconds: 80));
        await tester.tap(knob);
        await tester.pump();
      }

      await twice();
      expect(canvas.scale, closeTo(whole(), 1e-6));
      expect(canvas.zoomedIn, isFalse);
      await twice();
      expect(canvas.x, closeTo(-400, 0.01));
      expect(canvas.y, closeTo(-200, 0.01));
      expect(canvas.scale, closeTo(1, 1e-9));
      // Two slow taps are nothing.
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(knob);
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(knob);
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
          await tester.startGesture(tester.getCenter(knob));
      await finger.moveBy(const Offset(20, 0));
      await tester.pumpWidget(const SizedBox());
      await finger.moveBy(const Offset(20, 0));
      await finger.up();
      expect(tester.takeException(), isNull);
    });

    testWidgets('starts on the right; its dot drags it to any corner, at once',
        (tester) async {
      await show(tester, 1);
      expect(tester.getCenter(knob).dx, greaterThan(970 * 0.8));
      for (final (by, corner) in const [
        (Offset(-2000, -2000), Offset(46, 46)),
        (Offset(2000, 2000), Offset(970 - 46, 436 - 46)),
        (Offset(-2000, 0), Offset(46, 436 - 46)),
      ]) {
        final finger = await tester.startGesture(tester.getCenter(grip));
        await finger.moveBy(by);
        await finger.up();
        await tester.pump();
        expect(tester.getCenter(knob),
            offsetMoreOrLessEquals(corner, epsilon: 0.5));
      }
      expect(canvas.x, -400);
      expect(binding.options['phone-screen-items'], contains('stick'));
      // The panel opens over it: out of the way, and back.
      actions.setOpen(true);
      await settle(tester);
      expect(tester.getCenter(knob).dx, closeTo(panel + 46, 0.5));
      actions.setOpen(false);
      await settle(tester);
      expect(tester.getCenter(knob).dx, closeTo(46, 0.5));
    });

    testWidgets('goes as fast as set', (tester) async {
      Future<double> went(String speed) async {
        await show(tester, 1);
        binding.options['phone-move-stick-speed'] = speed;
        final finger = await tester.startGesture(tester.getCenter(knob));
        await finger.moveBy(const Offset(40, 0));
        for (var i = 0; i < 10; i++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
        await finger.up();
        final x = canvas.x;
        await tester.pumpWidget(const SizedBox());
        return -400 - x;
      }

      final usual = await went('');
      expect(usual, greaterThan(50));
      expect(await went('2.00'), closeTo(2 * usual, 1));
    });

    testWidgets('hold and drag places it, without moving the view',
        (tester) async {
      await show(tester, 1);
      final at = tester.getCenter(knob);
      final finger = await tester.startGesture(at);
      await tester.pump(const Duration(milliseconds: 600));
      await finger.moveBy(const Offset(-200, -100));
      await tester.pump(const Duration(milliseconds: 100));
      await finger.up();
      await tester.pump();
      expect(tester.getCenter(knob),
          offsetMoreOrLessEquals(at + const Offset(-200, -100), epsilon: 0.5));
      expect(canvas.x, -400);
      expect(binding.options['phone-screen-items'], isNotEmpty);
    });
  });
}
