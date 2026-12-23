import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/generated_bridge.dart';
import 'package:flutter_hbb/mobile/widgets/dictation.dart';
import 'package:flutter_hbb/mobile/widgets/edge_scroll_strip.dart';
import 'package:flutter_hbb/mobile/widgets/phone_keyboard.dart';
import 'package:flutter_hbb/mobile/widgets/side_panel.dart';
import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uuid/uuid.dart';

class _Binding extends Fake implements RustdeskImpl {
  final options = <String, String>{};
  final keys = <String>[];
  final scrolled = <int>[];

  @override
  Future<void> sessionSendMouse(
      {required UuidValue sessionId, required String msg, dynamic hint}) async {
    scrolled.add(int.parse((jsonDecode(msg) as Map)['y'] as String));
  }

  @override
  String mainGetLocalOption({required String key, dynamic hint}) =>
      options[key] ?? '';

  @override
  String mainGetBuildinOption({required String key, dynamic hint}) =>
      options[key] ?? '';

  @override
  Future<void> mainSetLocalOption(
      {required String key, required String value, dynamic hint}) async {
    options[key] = value;
  }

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
      dynamic hint}) async {
    keys.add([
      if (ctrl) 'ctrl',
      if (alt) 'alt',
      if (command) 'cmd',
      if (shift) 'shift',
      name,
    ].join('+'));
  }
}

class _Canvas extends Fake implements CanvasModel {
  @override
  double mobileLeftInset = 0;
  @override
  double get scale => 1;
  @override
  void setMobileLeftInset(double v) => mobileLeftInset = v;
}

class _FfiModel extends Fake implements FfiModel {
  @override
  bool get keyboard => true;
  @override
  bool get viewOnly => false;
  @override
  bool get touchMode => false;
  @override
  bool get isPeerAndroid => false;
  @override
  final PeerInfo pi = PeerInfo()..platform = kPeerPlatformMacOS;
}

class _FFI extends Fake implements FFI {
  @override
  final CanvasModel canvasModel = _Canvas();
  @override
  final FfiModel ffiModel = _FfiModel();
  @override
  final UuidValue sessionId = const Uuid().v4obj();
}

void main() {
  late _Binding binding;
  late _FFI ffi;

  setUp(() {
    binding = _Binding();
    platformFFI.setBindingForTesting(binding);
    ffi = _FFI();
  });

  Future<void> show(WidgetTester tester,
      {GlobalKey? shot,
      bool keyboard = false,
      Size size = const Size(2400, 1080)}) async {
    // The phone in landscape: 2400x1080 at 396 dpi.
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 2.475;
    addTearDown(tester.view.reset);
    void nop() {}
    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(fontFamily: 'Roboto'),
      home: RepaintBoundary(
        key: shot,
        child: Stack(children: [
          Container(color: const Color(0xFF212121)),
          Center(child: Container(width: 672, color: const Color(0xFFE8E8EE))),
          if (!keyboard)
          Positioned(
            top: 0,
            bottom: 0,
            left: 0,
            child: SidePanel(
              ffi: ffi,
              onDisconnect: nop,
              onKeyboard: nop,
              onDisplay: nop,
              onToggleTouchMode: nop,
              onGestures: nop,
              onChat: nop,
              onMore: nop,
            ),
          ),
          Positioned.fill(
            bottom: keyboard ? 230 : MicButton.size + 8,
            child: ScrollPad(ffi: ffi),
          ),
          if (!keyboard)
            Positioned(
              right: ScrollPad.edge,
              bottom: 6,
              child: Row(children: [
                SizedBox(
                  width: EdgeDesktopStrip.width,
                  height: EdgeDesktopStrip.height,
                  child: EdgeDesktopStrip(ffi: ffi),
                ),
                const SizedBox(width: 8),
                MicButton(onText: binding.keys.add),
              ]),
            ),
          if (keyboard)
            Positioned.fill(
              left: 6,
              right: 6,
              bottom: 4,
              child: PhoneKeyboard(
                ffi: ffi,
                onClose: () => binding.keys.add('closed'),
                onPhoneKeyboard: () => binding.keys.add('phone keyboard'),
                onPlaceChanged: nop,
                onDictated: binding.keys.add,
              ),
            ),
        ]),
      ),
    ));
  }

  testWidgets('sends Earshot and Mac shortcuts', (tester) async {
    await show(tester);
    for (final label in ['Read', 'Copy', 'Last app', 'Left']) {
      await tester.ensureVisible(find.text(label));
      await tester.tap(find.text(label));
      await tester.pump();
    }
    expect(binding.keys, [
      'ctrl+alt+VK_R',
      'cmd+VK_C',
      'cmd+VK_TAB',
      'ctrl+alt+cmd+VK_LEFT',
    ]);
  });

  testWidgets('keeps only the essential reading buttons', (tester) async {
    await show(tester);
    for (final label in ['Read', 'Pause', 'Stop']) {
      expect(find.text(label), findsOneWidget);
    }
    for (final label in [
      'Back',
      'Next',
      'Slower',
      'Faster',
      'At pointer',
      'Copied'
    ]) {
      expect(find.text(label), findsNothing);
    }
  });

  testWidgets('fits beside the picture, folds away and stays folded',
      (tester) async {
    await show(tester);
    expect(ffi.canvasModel.mobileLeftInset, SidePanel.width);
    expect(tester.getSize(find.byType(SidePanel)).width, lessThan(149));
    await tester.tap(find.byTooltip('Hide panel'));
    await tester.pump();
    expect(find.text('Read'), findsNothing);
    expect(ffi.canvasModel.mobileLeftInset, 0);
    expect(binding.options['phone-side-panel-closed'], 'Y');
    await tester.tap(find.descendant(
        of: find.byType(SidePanel),
        matching: find.byIcon(Icons.chevron_right)));
    await tester.pump();
    expect(find.text('Read'), findsOneWidget);
  });

  testWidgets('one swipe on the bottom pad moves one desktop', (tester) async {
    await show(tester);
    final pad = find.byType(EdgeDesktopStrip);
    expect(tester.getSize(pad).width, EdgeDesktopStrip.width);
    await tester.drag(pad, const Offset(-120, 0));
    await tester.drag(pad, const Offset(120, 0));
    await tester.drag(pad, const Offset(20, 0));
    await tester.pumpAndSettle();
    expect(binding.keys, ['ctrl+alt+cmd+VK_RIGHT', 'ctrl+alt+cmd+VK_LEFT']);
  });

  Finder kb(String label) => find.descendant(
      of: find.byType(PhoneKeyboard), matching: find.bySemanticsLabel(label));

  testWidgets('keyboard types letters, capitals and shortcuts', (tester) async {
    await show(tester, keyboard: true);
    for (final k in [
      ...['h', 'Shift', 'i', 'o', 'space', 'Delete'],
      ...['Command', 'c', 'v'],
      ...['Command', 'Shift', 'z'],
      ...['?123', '4', '#+=', '[', 'abc', 'Return'],
    ]) {
      await tester.tap(kb(k).first);
      await tester.pump();
    }
    expect(binding.keys, [
      ...['h', 'I', 'o', 'VK_SPACE', 'VK_BACK'],
      ...['cmd+VK_C', 'v'],
      'cmd+shift+VK_Z',
      ...['4', '[', 'VK_RETURN'],
    ]);
  });

  testWidgets('a second tap keeps Shift on, holding Delete repeats',
      (tester) async {
    await show(tester, keyboard: true);
    await tester.tap(kb('Shift'));
    await tester.pump();
    await tester.tap(kb('Shift'));
    await tester.pump();
    await tester.tap(kb('a'));
    await tester.pump();
    await tester.tap(kb('b'));
    await tester.pump();
    expect(binding.keys, ['A', 'B']);
    binding.keys.clear();
    final hold = await tester.startGesture(tester.getCenter(kb('Delete')));
    await tester.pump(const Duration(milliseconds: 410));
    await tester.pump(const Duration(milliseconds: 220));
    await hold.up();
    final sent = binding.keys.length;
    expect(sent, greaterThan(2));
    await tester.pump(const Duration(seconds: 1));
    expect(binding.keys.length, sent);
  });

  testWidgets('keyboard place and see-through are remembered', (tester) async {
    await show(tester, keyboard: true);
    await tester.tap(kb('Keyboard settings'));
    await tester.pump();
    await tester.tap(find.text('Split'));
    await tester.pump();
    expect(kb('space'), findsNWidgets(2));
    await tester.tap(find.text('Floating'));
    await tester.pump();
    final before = tester.getTopLeft(kb('q'));
    await tester.drag(
        find.bySemanticsLabel('Move keyboard'), const Offset(-100, -60));
    await tester.pump();
    expect(tester.getTopLeft(kb('q')).dx, lessThan(before.dx - 50));
    await tester.drag(find.byType(Slider), const Offset(60, 0));
    await tester.pump();
    expect(binding.options['phone-keyboard-place'], 'floating');
    expect(double.parse(binding.options['phone-keyboard-see-through']!),
        greaterThan(0.5));
    expect(PhoneKeyboard.coveredHeight(const Size(970, 436)), 0);
    await tester.tap(find.text('Phone keyboard'));
    expect(binding.keys, ['phone keyboard']);
  });

  testWidgets('keyboard fits upright too', (tester) async {
    for (final place in ['bottom', 'floating', 'split']) {
      binding.options['phone-keyboard-place'] = place;
      await tester.pumpWidget(const SizedBox());
      await show(tester, keyboard: true, size: const Size(1080, 2400));
      await tester.tap(kb('Keyboard settings'));
      await tester.pump();
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('scroll pad is clear of the edge, and a flick rolls until touched',
      (tester) async {
    await show(tester);
    final pad = find.descendant(
        of: find.byType(ScrollPad), matching: find.byType(GestureDetector));
    expect(tester.getRect(pad).right, closeTo(2400 / 2.475 - 24, 0.5));
    await tester.fling(pad, const Offset(0, -60), 1500);
    final atRelease = binding.scrolled.length;
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pump(const Duration(milliseconds: 100));
    expect(binding.scrolled.length, greaterThan(atRelease));
    expect(binding.scrolled.every((y) => y < 0), isTrue);
    final touch = await tester.startGesture(tester.getCenter(pad));
    final stopped = binding.scrolled.length;
    await tester.pump(const Duration(milliseconds: 200));
    expect(binding.scrolled.length, stopped);
    await touch.up();
    await tester.pumpAndSettle();
  });

  testWidgets('upright, the scroll pad starts below the picture',
      (tester) async {
    await show(tester, size: const Size(1080, 2400));
    final pad = find.descendant(
        of: find.byType(ScrollPad), matching: find.byType(GestureDetector));
    // The picture is 436 wide and centred, so it ends 141 below the middle.
    expect(tester.getRect(pad).top, greaterThan(2400 / 2.475 / 2 + 141));
  });

  testWidgets('hold and drag moves the scroll pad', (tester) async {
    await show(tester);
    final pad = find.descendant(
        of: find.byType(ScrollPad), matching: find.byType(GestureDetector));
    final before = tester.getCenter(pad);
    final hold = await tester.startGesture(before);
    await tester.pump(const Duration(milliseconds: 600));
    await hold.moveBy(const Offset(-200, 0));
    await hold.up();
    await tester.pumpAndSettle();
    expect(tester.getCenter(pad).dx, closeTo(before.dx - 200, 1));
    expect(binding.options['phone-scroll-pad-at'], isNotNull);
    expect(binding.scrolled, isEmpty);
  });

  testWidgets('dictated sentences are passed on, then the mic turns off',
      (tester) async {
    const ch = MethodChannel('phone_dictation');
    final calls = <String>[];
    final m = tester.binding.defaultBinaryMessenger;
    m.setMockMethodCallHandler(ch, (c) async {
      calls.add(c.method);
      return c.method == 'start' ? true : null;
    });
    Future<void> fromPhone(String method, [Object? arg]) async {
      await m.handlePlatformMessage(ch.name,
          ch.codec.encodeMethodCall(MethodCall(method, arg)), (_) {});
      await tester.pump();
    }

    await show(tester);
    // Leaving while the permission is still being asked must not open the mic.
    final asking = PhoneDictation.shared.toggle(binding.keys.add);
    PhoneDictation.shared.cancel();
    await asking;
    expect(calls, isEmpty);
    expect(PhoneDictation.shared.on, isFalse);

    await tester.tap(find.byType(MicButton));
    await tester.pump();
    await fromPhone('partial', 'hello wor');
    expect(PhoneDictation.shared.partial, 'hello wor');
    await fromPhone('text', 'hello world');
    expect(binding.keys, ['hello world']);
    await tester.tap(find.byType(MicButton));
    await tester.pump();
    expect(calls, ['start', 'stop']);
    await fromPhone('stopped');
    expect(PhoneDictation.shared.on, isFalse);
    expect(PhoneDictation.shared.partial, '');
  });

  testWidgets('hides what an administrator hid', (tester) async {
    binding.options[kOptionHideToolbarDisplaySettings] = 'Y';
    binding.options[kOptionHideToolbarKeyboardSettings] = 'Y';
    await show(tester);
    for (final label in ['Display', 'Pointer', 'Gestures']) {
      expect(find.text(label), findsNothing);
    }
    expect(find.text('Keyboard'), findsOneWidget);
  });

  // PANEL_SHOT=<dir> writes pictures of the panel, to look at without a phone.
  final dir = Platform.environment['PANEL_SHOT'];
  testWidgets('picture', (tester) async {
    await tester.runAsync(() async {
      final fonts = '${Platform.environment['FLUTTER_ROOT']}'
          '/bin/cache/artifacts/material_fonts';
      for (final f in {
        'Roboto': 'Roboto-Regular.ttf',
        'MaterialIcons': 'MaterialIcons-Regular.otf'
      }.entries) {
        final bytes = await File('$fonts/${f.value}').readAsBytes();
        await (FontLoader(f.key)
              ..addFont(Future.value(bytes.buffer.asByteData())))
            .load();
      }
    });
    final key = GlobalKey();
    await show(tester, shot: key);
    Future<void> save(String name) => tester.runAsync(() async {
          final b =
              key.currentContext!.findRenderObject() as RenderRepaintBoundary;
          final image = await b.toImage(pixelRatio: 1.3);
          final png = await image.toByteData(format: ui.ImageByteFormat.png);
          await File('$dir/$name.png').writeAsBytes(png!.buffer.asUint8List());
        });
    await save('panel-top');
    await tester.drag(
        find.byType(SingleChildScrollView), const Offset(0, -2000));
    await tester.pumpAndSettle();
    await save('panel-end');
    await tester.tap(find.byTooltip('Hide panel'));
    await tester.pump();
    await save('panel-folded');
    for (final place in ['bottom', 'floating', 'split']) {
      binding.options['phone-keyboard-place'] = place;
      await tester.pumpWidget(const SizedBox());
      await show(tester, shot: key, keyboard: true);
      if (place == 'split') {
        await tester.tap(kb('Keyboard settings'));
        await tester.pump();
      }
      await save('keyboard-$place');
    }
    binding.options['phone-keyboard-place'] = 'bottom';
    await tester.pumpWidget(const SizedBox());
    await show(tester,
        shot: key, keyboard: true, size: const Size(1080, 2400));
    await save('keyboard-upright');
  }, skip: dir == null);
}
