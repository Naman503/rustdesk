import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/generated_bridge.dart' hide Display;
import 'package:flutter_hbb/mobile/widgets/dictation.dart';
import 'package:flutter_hbb/mobile/widgets/desktop_buttons.dart';
import 'package:flutter_hbb/mobile/widgets/earshot_link.dart';
import 'package:flutter_hbb/mobile/widgets/desktop_pictures.dart';
import 'package:flutter_hbb/mobile/widgets/edge_scroll_strip.dart';
import 'package:flutter_hbb/mobile/widgets/erase_button.dart';
import 'package:flutter_hbb/mobile/widgets/fast_lane.dart';
import 'package:flutter_hbb/mobile/widgets/flow_field.dart';
import 'package:flutter_hbb/mobile/widgets/phone_keyboard.dart';
import 'package:flutter_hbb/mobile/widgets/mac_room.dart';
import 'package:flutter_hbb/mobile/widgets/move_stick.dart';
import 'package:flutter_hbb/mobile/widgets/panel_actions.dart';
import 'package:flutter_hbb/mobile/widgets/pointer_speed.dart';
import 'package:flutter_hbb/mobile/widgets/screen_items.dart';
import 'package:flutter_hbb/mobile/widgets/screen_layer.dart';
import 'package:flutter_hbb/mobile/widgets/side_panel.dart';
import 'package:flutter_hbb/mobile/widgets/trackpad_touch.dart';
import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/mobile/widgets/speed_choices.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uuid/uuid.dart';

class _Binding extends Fake implements RustdeskImpl {
  final options = <String, String>{};
  final pictures = <String>[];

  @override
  Future<void> sessionSetCustomImageQuality(
      {required UuidValue sessionId, required int value, dynamic hint}) async {
    pictures.add('quality $value');
  }

  @override
  Future<void> sessionSetCustomFps(
      {required UuidValue sessionId, required int fps, dynamic hint}) async {
    pictures.add('fps $fps');
  }

  @override
  Future<String> sessionAlternativeCodecs(
          {required UuidValue sessionId, dynamic hint}) async =>
      '{"vp8":true,"av1":false,"h264":false,"h265":true}';

  @override
  Future<String?> sessionGetOption(
          {required UuidValue sessionId,
          required String arg,
          dynamic hint}) async =>
      options[arg];

  @override
  Future<void> sessionPeerOption(
      {required UuidValue sessionId,
      required String name,
      required String value,
      dynamic hint}) async {
    options[name] = value;
  }

  @override
  Future<void> sessionChangePreferCodec(
      {required UuidValue sessionId, dynamic hint}) async {
    pictures.add('encoder ${options['codec-preference']}');
  }

  @override
  Future<void> sessionToggleOption(
      {required UuidValue sessionId,
      required String value,
      dynamic hint}) async {
    options[value] = options[value] == 'Y' ? '' : 'Y';
  }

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
  bool sessionGetToggleOptionSync(
          {required UuidValue sessionId, required String arg, dynamic hint}) =>
      options[arg] == 'Y';

  @override
  String? sessionGetReverseMouseWheelSync(
          {required UuidValue sessionId, dynamic hint}) =>
      options['reverse wheel'];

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

class _Canvas extends Fake with ChangeNotifier implements CanvasModel {
  @override
  bool zoomedIn = false;
  @override
  bool get canZoomBack => false;
  @override
  double mobileLeftInset = 0;
  @override
  double get scale => 1;
  @override
  int getDisplayWidth() => 2000;
  @override
  void setMobileLeftInset(double v) => mobileLeftInset = v;
}

class _FfiModel extends Fake implements FfiModel {
  @override
  bool get keyboard => true;
  @override
  bool get viewOnly => false;
  @override
  bool touchMode = false;
  @override
  bool get isPeerAndroid => false;
  @override
  final PeerInfo pi = PeerInfo()..platform = kPeerPlatformMacOS;
}

class _Cursor extends Fake implements CursorModel {
  int asked = 0;

  /// As if beside the picture.
  @override
  Future<bool> move(double x, double y) async {
    asked++;
    return false;
  }
}

class _Images extends Fake implements ImageModel {
  @override
  ui.Image? image;
}

class _FFI extends Fake implements FFI {
  @override
  final ImageModel imageModel = _Images();
  @override
  late final QualityMonitorModel qualityMonitorModel =
      QualityMonitorModel(WeakReference(this));
  @override
  final CanvasModel canvasModel = _Canvas();
  @override
  final CursorModel cursorModel = _Cursor();
  @override
  final FfiModel ffiModel = _FfiModel();
  @override
  final UuidValue sessionId = const Uuid().v4obj();
}

void main() {
  late _Binding binding;
  late _FFI ffi;
  late PanelActions panelActions;
  var private = false, canHide = true;

  setUp(() {
    private = false;
    canHide = true;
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
    ScreenItems.shared.hold(upright: size.height > size.width, again: true);
    final actions = panelActions = PanelActions(
      ffi: ffi,
      onDisconnect: nop,
      onKeyboard: nop,
      onDisplay: nop,
      onToggleTouchMode: nop,
      onGestures: nop,
      onChat: nop,
      onMore: nop,
      isPrivate: () => private,
      onPrivate: (_) => canHide ? () => private = !private : null,
    );
    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(fontFamily: 'Roboto'),
      home: RepaintBoundary(
        key: shot,
        child: Stack(children: [
          Container(color: const Color(0xFF212121)),
          Center(child: Container(width: 672, color: const Color(0xFFE8E8EE))),
          Positioned.fill(
            child: ScreenLayer(
              actions: actions,
              onDictated: binding.keys.add,
              onEnter: () => binding.keys.add('Enter'),
              panel: !keyboard,
              covered: keyboard ? PhoneKeyboard.coveredHeight(size / 2.475) : 0,
            ),
          ),
          if (!keyboard)
            Positioned(
                top: 0,
                bottom: 0,
                left: 0,
                // As the page does: away while the screen is arranged.
                child: ValueListenableBuilder<bool>(
                    valueListenable: ScreenItems.shared.editing,
                    builder: (_, editing, __) => editing
                        ? const SizedBox.shrink()
                        : SidePanel(actions: actions))),
          const Positioned.fill(child: CameraWindow()),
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
    await tester.tap(find.byType(PanelArrow));
    await tester.pump();
    expect(find.text('Read'), findsOneWidget);
  });

  testWidgets('desktop buttons go grey where there is no desktop',
      (tester) async {
    final d = MacDesktops.shared;
    addTearDown(d.unknown);
    await show(tester);
    final left = find.bySemanticsLabel('Desktop to the left');
    final right = find.bySemanticsLabel('Desktop to the right');
    const l = 'ctrl+alt+cmd+VK_LEFT', r = 'ctrl+alt+cmd+VK_RIGHT';
    Future<void> tap(Finder f) async {
      await tester.tap(f);
      await tester.pump();
    }

    // Not known: both work.
    await tap(left);
    await tap(right);
    expect(binding.keys, [l, r]);

    // The first of three: nothing to the left.
    binding.keys.clear();
    d.told(0, 3);
    await tester.pump();
    await tap(left);
    expect(binding.keys, isEmpty);
    // Quick taps stop at the last one, before the Mac has said anything.
    await tap(right);
    await tap(right);
    await tap(right);
    expect(binding.keys, [r, r]);
    // An answer on the way there doesn't open the button again.
    d.told(1, 3);
    await tester.pump();
    await tap(right);
    expect(binding.keys, [r, r]);
    d.told(2, 3);
    await tester.pump();
    expect((d.hasLeft, d.hasRight), (true, false));

    // The Mac didn't switch: back to where it really is.
    await tap(left);
    await tap(left);
    expect(d.hasLeft, false);
    await tester.pump(const Duration(seconds: 4));
    expect((d.hasLeft, d.hasRight), (true, false));

    // A desktop was added on the right.
    d.told(2, 4);
    expect(d.hasRight, true);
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
    await tester.drag(find.byType(Slider), const Offset(60, 0));
    await tester.pump();
    expect(binding.options['phone-keyboard-place'], 'floating');
    expect(double.parse(binding.options['phone-keyboard-see-through']!),
        greaterThan(0.5));
    expect(PhoneKeyboard.coveredHeight(const Size(970, 436)), 0);
    await tester.tap(find.text('Phone keyboard'));
    expect(binding.keys, ['phone keyboard']);
  });

  testWidgets('the keyboard floats, small, and is moved and resized',
      (tester) async {
    await show(tester, keyboard: true);
    Rect keys() => tester.getRect(kb('esc')).expandToInclude(
        tester.getRect(kb('Hide keyboard'))
            .expandToInclude(tester.getRect(kb('Return'))));
    final first = keys();
    // Under a sixth of the screen.
    expect(first.width * first.height, lessThan(970 * 436 / 6));
    await tester.drag(find.bySemanticsLabel('Move keyboard'),
        const Offset(200, -100));
    await tester.pump();
    final moved = keys();
    expect(moved.left, greaterThan(first.left + 150));
    expect(moved.top, lessThan(first.top - 50));
    await tester.drag(find.bySemanticsLabel('Resize keyboard'),
        const Offset(150, -90));
    await tester.pump();
    final bigger = keys();
    expect(bigger.width, greaterThan(moved.width + 100));
    expect(bigger.height, greaterThan(moved.height + 50));
    // The bottom left corner stays put.
    expect(bigger.left, closeTo(moved.left, 1));
    expect(bigger.bottom, closeTo(moved.bottom, 1));
    // Both are remembered, and dragging far off never loses it.
    await tester.pumpWidget(const SizedBox());
    await show(tester, keyboard: true);
    expect(keys().left, closeTo(bigger.left, 1));
    expect(keys().height, closeTo(bigger.height, 1));
    await tester.drag(find.bySemanticsLabel('Resize keyboard'),
        const Offset(-3000, 3000));
    await tester.drag(
        find.bySemanticsLabel('Move keyboard'), const Offset(3000, 3000));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(const Rect.fromLTWH(0, 0, 970, 437).contains(keys().center), isTrue);
    await tester.tap(kb('a'));
    expect(binding.keys, ['a']);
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
    // What shows stays clear of where a thumb slips off and Android sees Back.
    final bar = find.descendant(
        of: pad, matching: find.byType(AnimatedContainer));
    expect(2400 / 2.475 - tester.getRect(bar).right, greaterThan(16));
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
    expect(binding.options['phone-screen-items'], contains('scroll'));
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

  testWidgets('Erase takes a letter, and held first letters, then words',
      (tester) async {
    await show(tester);
    final erase = find.byType(EraseButton);
    await tester.tap(erase);
    await tester.pump(const Duration(seconds: 2));
    expect(binding.keys, ['VK_BACK']);

    binding.keys.clear();
    final finger = await tester.startGesture(tester.getCenter(erase));
    await tester.pump(EraseButton.hold);
    for (var i = 1; i < EraseButton.letters; i++) {
      await tester.pump(EraseButton.letter);
    }
    expect(binding.keys, List.filled(EraseButton.letters + 1, 'VK_BACK'));
    await tester.pump(EraseButton.letter);
    await tester.pump(EraseButton.word);
    expect(binding.keys.sublist(EraseButton.letters + 1),
        ['alt+VK_BACK', 'alt+VK_BACK']);
    await finger.up();
    final sent = binding.keys.length;
    await tester.pump(const Duration(seconds: 2));
    expect(binding.keys.length, sent);
  });

  testWidgets('Wispr Flow writes to the Mac without the keyboard',
      (tester) async {
    const channel = MethodChannel('phone_flow');
    final messenger = tester.binding.defaultBinaryMessenger;
    final calls = <String>[], typed = <String>[];
    var there = true;
    messenger.setMockMethodCallHandler(channel, (c) async {
      calls.add(c.method);
      return c.method == 'stop' ? null : there;
    });
    Future<void> tell(String method, String arg) =>
        messenger.handlePlatformMessage(
            'phone_flow',
            const StandardMethodCodec()
                .encodeMethodCall(MethodCall(method, arg)),
            (_) {});
    final flow = FlowField.shared..onText = typed.add;
    await flow.look();
    await tester.pumpWidget(MaterialApp(
        home: Center(child: MicButton(onText: (_) => fail('not Google')))));
    expect(find.byIcon(Icons.graphic_eq), findsOneWidget);

    await tester.tap(find.byType(MicButton));
    expect(calls, ['available'], reason: 'nothing can be typed now');
    flow.setPossible(true);
    await tester.tap(find.byType(MicButton));
    expect(calls, ['available', 'start']);
    await tell('state', 'armed');
    await tester.pump();
    expect(find.bySemanticsLabel('Stop dictation'), findsOneWidget);
    await tell('text', 'said this');
    expect(typed, ['said this']);

    // Again: away with it. The same when typing is no longer possible.
    await tester.tap(find.byType(MicButton));
    expect(calls.last, 'stop');
    await tell('state', 'writing');
    await tester.tap(find.byType(MicButton));
    expect(calls.last, 'start');
    calls.clear();
    flow.setPossible(false);
    flow.setPossible(false);
    expect(calls, ['stop']);

    // Not on this phone: the phone's own dictation.
    await tell('state', 'idle');
    there = false;
    await flow.look();
    await tester.pump();
    expect(find.byIcon(Icons.mic), findsOneWidget);
    flow.onText = null;
    messenger.setMockMethodCallHandler(channel, null);
  });

  testWidgets('Private hides the Mac\'s screen, and lights while it does',
      (tester) async {
    await show(tester);
    final button = find.bySemanticsLabel('Private');
    await tester.scrollUntilVisible(button, 100,
        scrollable: find
            .descendant(
                of: find.byType(SidePanel), matching: find.byType(Scrollable))
            .first);
    expect(find.byIcon(Icons.visibility), findsOneWidget);
    await tester.tap(button);
    expect(private, isTrue);
    panelActions.privacyChanged();
    await tester.pump();
    expect(find.byIcon(Icons.visibility_off), findsOneWidget);
    FastLane.shared
      ..setDark(true)
      ..darkTold({'exposed': true});
    await tester.pump(const Duration(seconds: 1));
    expect(find.byIcon(Icons.visibility_off), findsNothing);
    expect(find.bySemanticsLabel('Exposed'), findsOneWidget);
    FastLane.shared.setDark(false);
    panelActions.privacyChanged();
    await tester.pump();
    // Off again, whether or not the Mac still says it can.
    await tester.tap(button);
    expect(private, isFalse);
    canHide = false;
    await tester.tap(button);
    expect(private, isFalse);
  });

  test('nothing starts on top of another thing', () {
    const round = Size.square(MicButton.size);
    const desktop = Size(DesktopButton.width, DesktopButton.height);
    const sizes = {
      'scroll': Size(ScrollPad.width, ScrollPad.height),
      'stick': Size.square(MoveStick.size),
      'left': desktop,
      'right': desktop,
      'mic': round,
      'enter': round,
      'erase': round,
    };
    for (final upright in [false, true]) {
      final box = upright ? const Size(436, 970) : const Size(970, 436);
      final rects = {
        for (final e in sizes.entries)
          e.key: Rect.fromCenter(
              center: ScreenLayer.home(e.key, box, upright),
              width: e.value.width,
              height: e.value.height)
      };
      for (final a in rects.entries) {
        expect((Offset.zero & box).intersect(a.value), a.value, reason: a.key);
        for (final b in rects.entries.where((b) => b.key != a.key)) {
          expect(a.value.overlaps(b.value), isFalse,
              reason: '${a.key} on ${b.key}, upright: $upright');
        }
      }
    }
  });

  testWidgets('Enter waits for the last dictated words', (tester) async {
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
    await tester.tap(find.byType(EnterButton));
    expect(binding.keys, ['Enter']);
    binding.keys.clear();
    await tester.tap(find.byType(MicButton));
    await tester.pump();
    await tester.tap(find.byType(EnterButton));
    await tester.tap(find.byType(EnterButton));
    await tester.pump();
    expect(binding.keys, isEmpty);
    await fromPhone('text', 'send this');
    await fromPhone('stopped');
    expect(binding.keys, ['send this', 'Enter']);
    expect(calls, ['start', 'stop']);
    await tester.pumpAndSettle();

    // On the keyboard, Shift still counts when Return has to wait.
    binding.keys.clear();
    await tester.pumpWidget(const SizedBox());
    await show(tester, keyboard: true);
    await tester.tap(kb('Dictate').first);
    await tester.pump();
    await tester.tap(kb('Shift'));
    await tester.tap(kb('Return'));
    await tester.pump();
    await fromPhone('stopped');
    expect(binding.keys, ['shift+VK_RETURN']);
    await tester.pumpAndSettle();
  });

  group('fast lane', () {
    const ch = MethodChannel('earshot_link');
    final lane = FastLane.shared;
    late List<Object?> sent;
    late UuidValue session;
    var clock = DateTime(2026);
    void later(int ms) => clock = clock.add(Duration(milliseconds: ms));

    setUp(() {
      sent = [];
      lane.now = () => clock;
      session = const Uuid().v4obj();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(ch, (c) async {
        final a = c.arguments as Map?;
        sent.add(c.method == 'input' ? jsonDecode(a!['json']) : c.method);
        return null;
      });
      final display = Display()
        ..x = 0
        ..y = 0
        ..width = 3600
        ..height = 2338;
      lane.attach(session, () => display);
    });
    tearDown(() {
      lane.detach(session);
      lane.now = DateTime.now;
    });

    test('takes nothing until the Mac allowed this phone', () {
      expect(lane.key(session, 'VK_A'), isFalse);
      lane.told({'control': 'ask'});
      expect(lane.mouse(session, '{"x":"1","y":"1"}'), isFalse);
      expect(lane.text(session, 'hi'), isFalse);
      lane.told({'control': 'on'});
      // What went the usual way may still be waiting there.
      expect(lane.key(session, 'VK_A'), isFalse);
      later(1600);
      expect(lane.key(session, 'VK_A'), isTrue);
      expect(lane.key(const Uuid().v4obj(), 'VK_A'), isFalse);
      lane.setWanted(false);
      expect(lane.key(session, 'VK_A'), isFalse);
      lane.setWanted(true);
      lane.detach(session);
      expect(lane.key(session, 'VK_A'), isFalse);
      expect(sent.length, 1);
    });

    test('sends clicks, scrolling, keys and text', () {
      lane.told({'control': 'on'});
      lane.mouse(session, '{"x":"1800","y":"1169"}');
      lane.mouse(session, '{"type":"down","buttons":"left"}');
      lane.mouse(session, '{"type":"up","buttons":"left","command":"true"}');
      lane.mouse(session, '{"type":"trackpad","x":"0","y":"-7"}');
      lane.key(session, 'VK_RETURN');
      lane.key(session, 'h');
      lane.key(session, 'VK_C', command: true);
      lane.key(session, '{', command: true);
      lane.key(session, 'VK_LEFT', ctrl: true, alt: true, command: true);
      lane.text(session, 'hello there ');
      expect(sent, [
        {'t': 'm', 'x': 0.5, 'y': 0.5, 'ox': 0, 'oy': 0},
        {'t': 'b', 'b': 'left', 'd': true, 'm': []},
        {
          't': 'b',
          'b': 'left',
          'd': false,
          'm': ['cmd']
        },
        {'t': 'w', 'x': 0, 'y': -7, 'px': true, 'm': []},
        {'t': 'k', 'c': 36, 'p': 'press', 'm': []},
        {'t': 's', 's': 'h'},
        {
          't': 'k',
          'c': 8,
          'p': 'press',
          'm': ['cmd']
        },
        {
          't': 'k',
          'c': 33,
          'p': 'press',
          'm': ['shift', 'cmd']
        },
        {'t': 'd', 'to': 'left'},
        {'t': 's', 's': 'hello there '},
      ]);
      // Keys it doesn't know go the usual way.
      expect(lane.key(session, 'VK_INSERT'), isFalse);
    });

    test('a release goes the way its press went', () {
      lane.mouse(session, '{"type":"down","buttons":"left"}');
      lane.told({'control': 'on'});
      later(5000);
      expect(lane.mouse(session, '{"x":"9","y":"9"}'), isFalse);
      expect(lane.mouse(session, '{"type":"up","buttons":"left"}'), isFalse);
      later(1600);
      expect(lane.mouse(session, '{"type":"down","buttons":"left"}'), isTrue);
      lane.setWanted(false);
      expect(lane.mouse(session, '{"type":"up","buttons":"left"}'), isTrue);
      expect(sent.length, 2);
    });

    test('follows the swap and reverse settings', () {
      lane.told({'control': 'on'});
      binding.options.addAll({
        'swap-left-right-mouse': 'Y',
        'allow_swap_key': 'Y',
        'reverse wheel': 'Y'
      });
      lane.mouse(session, '{"type":"down","buttons":"left"}');
      lane.mouse(session, '{"type":"wheel","x":"0","y":"2"}');
      lane.key(session, 'VK_C', ctrl: true);
      expect([for (final e in sent) (e as Map)..remove('t')], [
        {'b': 'right', 'd': true, 'm': []},
        {'x': 0, 'y': -2, 'px': false, 'm': []},
        {
          'c': 8,
          'p': 'press',
          'm': ['cmd']
        },
      ]);
    });

    testWidgets('two fingers zoom or scroll, never both', (tester) async {
      final pad = TrackpadTouch(ffi);
      addTearDown(pad.dispose);
      lane.told({'control': 'on'});
      expect(pad.on, isFalse);
      lane.setTrackpad(true);
      addTearDown(() => lane.setTrackpad(false));
      expect(pad.on, isTrue);
      expect(binding.options['phone-trackpad'], 'Y');

      Future<void> fingers(List<(double, double)> to,
          {int count = 2, Velocity v = Velocity.zero}) async {
        pad.start();
        for (final (y, scale) in to) {
          pad.update(ScaleUpdateDetails(
              localFocalPoint: Offset(100, y),
              scale: scale,
              pointerCount: count));
          await tester.pump(const Duration(milliseconds: 12));
        }
        pad.end(ScaleEndDetails(velocity: v));
        await tester.pump(const Duration(milliseconds: 12));
      }

      await fingers([(100, 1), (102, 1.1), (103, 1.21), (103, 1.21)]);
      expect([for (final e in sent) (e as Map)['t']], ['z', 'z', 'z']);
      expect((sent[0] as Map)['by'], closeTo(0.1, 1e-9));
      expect((sent[1] as Map)['by'], closeTo(0.1, 1e-9));
      expect(sent[2], {'t': 'z', 'end': true});

      sent.clear();
      binding.scrolled.clear();
      await fingers([(100, 1), (120, 1.02), (150, 1.04)]);
      expect(binding.scrolled, [20, 30]);
      expect(sent, isEmpty);
      // A resting pair of fingers, or a single one, does nothing.
      binding.scrolled.clear();
      await fingers([(100, 1), (103, 1.02)]);
      await fingers([(100, 1), (190, 1)], count: 1);
      expect(binding.scrolled, isEmpty);
      expect(sent, isEmpty);

      // A flick rolls on, until a finger comes down.
      await fingers([(100, 1), (120, 1)],
          v: const Velocity(pixelsPerSecond: Offset(0, 2000)));
      // The roll runs on real time.
      await tester.runAsync(
          () => Future.delayed(const Duration(milliseconds: 60)));
      await tester.pump(const Duration(milliseconds: 40));
      expect(binding.scrolled.length, greaterThan(1));
      pad.stopRolling();
      final n = binding.scrolled.length;
      await tester.pump(const Duration(milliseconds: 100));
      expect(binding.scrolled.length, n);

      // The lane drops in the middle and comes back: no leap to catch up.
      ScaleUpdateDetails to(double scale) => ScaleUpdateDetails(
          localFocalPoint: const Offset(100, 100),
          scale: scale,
          pointerCount: 2);
      pad.start();
      pad.update(to(1));
      pad.update(to(1.2));
      await tester.pump(const Duration(milliseconds: 12));
      lane.told({'control': 'off'});
      pad.update(to(2));
      await tester.pump(const Duration(milliseconds: 12));
      lane.told({'control': 'on'});
      sent.clear();
      pad.update(to(2.2));
      pad.update(to(2.42));
      await tester.pump(const Duration(milliseconds: 12));
      expect((sent.single as Map)['by'], closeTo(0.1, 1e-9));
      pad.start();
      await tester.pump(const Duration(milliseconds: 12));

      // Fingers beside the picture: neither scrolls nor rolls on.
      final cursor = ffi.cursorModel as _Cursor;
      (ffi.ffiModel as _FfiModel).touchMode = true;
      binding.scrolled.clear();
      const fast = Velocity(pixelsPerSecond: Offset(0, 2000));
      await fingers([(100, 1), (120, 1)], v: fast);
      await tester.pump(const Duration(milliseconds: 100));
      expect(cursor.asked, 1);
      expect(binding.scrolled, isEmpty);
      sent.clear();

      // Without the fast lane two fingers move the phone's own view.
      lane.setWanted(false);
      expect(pad.on, isFalse);
      lane.pinch(0.2);
      expect(sent, isEmpty);
    });

    test('knows its own pointer moves when they come back', () {
      lane.told({'control': 'on'});
      lane.mouse(session, '{"x":"100","y":"200"}');
      expect(lane.isOwnMove(101, 199), isTrue);
      expect(lane.isOwnMove(300, 200), isFalse);
      lane.mouse(session, '{"x":"500","y":"200"}');
      expect(lane.isOwnMove(500, 200), isTrue);
      expect(lane.isOwnMove(100, 200), isFalse);
      later(16000);
      expect(lane.isOwnMove(500, 200), isFalse);
    });

    test('the laptop goes dark before its screen changes size', () {
      lane.setPicture(Picture.fastest);
      lane.setDark(true);
      expect(sent, isEmpty, reason: 'nobody to tell yet');
      lane.told({'control': 'on', 'fast': false});
      expect(sent, ['dark', 'fast']);
      // The link dropped and came back: told again.
      lane.lost();
      lane.told({'control': 'on', 'fast': false});
      expect(sent, ['dark', 'fast', 'dark', 'fast']);
      lane.setDark(true);
      expect(sent.length, 4);
      lane.setDark(false);
      expect(sent.last, 'dark');
      // A screen that can't go black must not pass for private.
      lane.darkTold({'exposed': true});
      expect(lane.exposed, isFalse, reason: 'late: off by now');
      lane.setDark(true);
      lane.darkTold({'exposed': true});
      expect(lane.exposed, isTrue);
      lane.setDark(false);
      expect(lane.exposed, isFalse);
      // Not carried into the next session.
      lane.setDark(true);
      lane.attach(session, () => null);
      sent.clear();
      lane.lost();
      lane.told({'control': 'on', 'fast': true});
      expect(sent, isNot(contains('dark')));
    });

    test('the chosen picture comes back with the phone', () {
      binding.pictures.clear();
      lane.setPicture(Picture.fastest);
      expect(binding.pictures, ['quality 12', 'fps 60']);
      lane.told({'control': 'on', 'fast': false});
      lane.lost();
      lane.told({'control': 'on', 'fast': false});
      expect(sent, ['fast', 'fast']);
      // Only what changed is sent.
      binding.pictures.clear();
      lane.setPicture(Picture.fastest.copyWith(fps: 30));
      expect(binding.pictures, ['fps 30']);
      // The next session starts with it.
      lane.detach(session);
      lane.attach(session, () => null);
      expect(lane.picture, const Picture('small', 12, 30));
      // Chosen before there were choices.
      binding.options
        ..remove('phone-picture')
        ..['phone-fast-mode'] = 'Y';
      lane.attach(session, () => null);
      expect(lane.picture, Picture.fast);
    });
  });

  testWidgets('Play and Stop stay when the panel is closed', (tester) async {
    Future<void> tell(String method, String json) async {
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
          'earshot_link',
          const StandardMethodCodec().encodeMethodCall(MethodCall(method, json)),
          (_) {});
      await tester.pump();
    }

    Future<void> state(String v) => tell('reading', '{"state":"$v"}');
    binding.options['phone-side-panel-closed'] = 'Y';
    addTearDown(() => binding.options.remove('phone-side-panel-closed'));
    await show(tester);
    await tell('hello', '{}');
    addTearDown(() => EarshotLink.shared.connected = false);
    binding.keys.clear();
    final play = find.byIcon(Icons.play_arrow), stop = find.byIcon(Icons.stop);
    await tester.tap(stop);
    expect(binding.keys, isEmpty, reason: 'nothing is being read');
    await tester.tap(play);
    await state('speaking');
    await tester.tap(stop);
    await state('paused');
    await tester.tap(find.bySemanticsLabel('Go on reading'));
    await state('idle');
    expect(binding.keys,
        [for (final k in 'RSP'.split('')) 'ctrl+alt+VK_$k']);
  });

  group('own layout', () {
    final items = ScreenItems.shared;
    Finder frame(String id) => find.byKey(ValueKey('frame-$id'));
    Future<void> tap(WidgetTester tester, Finder f) async {
      await tester.ensureVisible(f);
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    Future<void> customise(WidgetTester tester) async {
      await show(tester);
      addTearDown(items.finish);
      await tap(tester, find.text('Customise'));
      // The page takes the panel away while arranging; here it's closed first.
    }

    testWidgets('a button from the panel goes on the screen, moves and stays',
        (tester) async {
      await customise(tester);
      await tap(tester, find.text('Add buttons'));
      await tap(tester, find.text('Copy').last);
      expect(items.selected, 'copy');
      expect(items.look('copy'), isNotNull);
      await tap(tester, find.byTooltip('Back'));
      final was = tester.getCenter(frame('copy'));
      await tester.drag(frame('copy'), const Offset(-60, -83));
      await tester.pumpAndSettle();
      expect(tester.getCenter(frame('copy')),
          offsetMoreOrLessEquals(was + const Offset(-60, -83), epsilon: 6));
      expect(binding.keys, isEmpty, reason: 'nothing reaches the Mac');
      await tester.drag(
          find.byKey(const Key('edit-corner')), const Offset(30, 30));
      await tester.pumpAndSettle();
      expect(items.look('copy')!.size, greaterThan(1.3));
      await tester.drag(find.byType(Slider).last, const Offset(300, 0));
      await tester.pumpAndSettle();
      expect(items.look('copy')!.opacity, closeTo(ItemLook.faintest, 1e-6));
      final at = tester.getRect(frame('copy'));
      await tap(tester, find.text('Done'));
      expect(frame('copy'), findsNothing);

      // The next time, and it works.
      await tester.pumpWidget(const SizedBox());
      await show(tester);
      final button = find.byKey(const ValueKey('copy'));
      expect(tester.getRect(button), rectMoreOrLessEquals(at, epsilon: 1));
      await tester.tap(button);
      expect(binding.keys, ['cmd+VK_C']);
    });

    testWidgets('things come off, and undo and start over bring them back',
        (tester) async {
      await customise(tester);
      await tap(tester, frame('mic'));
      expect(find.text('Microphone'), findsOneWidget);
      await tap(tester, find.text('Take off'));
      expect(frame('mic'), findsNothing);
      await tap(tester, find.byTooltip('Undo').first);
      expect(frame('mic'), findsOneWidget);
      await tap(tester, frame('mic'));
      await tap(tester, find.text('Take off'));
      await tap(tester, find.text('Start over'));
      expect(frame('mic'), findsOneWidget);
      expect(binding.options['phone-screen-items'], '');
      // Without its arrow the panel would be lost.
      await tap(tester, frame('panel'));
      expect(find.text('Take off'), findsNothing);
      items.remove('panel');
      expect(items.look('panel'), isNotNull);
    });

    testWidgets('nothing gets lost off the screen, or by a broken layout',
        (tester) async {
      binding.options['phone-screen-items'] =
          '{"mic":{"x":9,"y":-3,"s":50,"o":0},"copy":{"x":"?"},"nope":{}}';
      await show(tester);
      final mic = tester.getRect(find.byKey(const ValueKey('mic')));
      expect(mic.right, closeTo(2400 / 2.475, 0.5));
      expect(mic.top, closeTo(0, 0.5));
      expect(items.look('mic')!.size, ItemLook.biggest);
      expect(items.look('mic')!.opacity, ItemLook.faintest);
      binding.options['phone-screen-items'] = '{broken';
      await tester.pumpWidget(const SizedBox());
      await show(tester);
      expect(find.byType(MicButton), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the card always comes back', (tester) async {
      await customise(tester);
      await tap(tester, frame('mic'));
      final corner = await tester
          .startGesture(tester.getCenter(find.byKey(const Key('edit-corner'))));
      await corner.moveBy(const Offset(20, 20));
      await tester.pump();
      items.select(null);
      await tester.pumpAndSettle();
      await corner.up();
      await tap(tester, find.text('Done'));
      expect(items.editing.value, isFalse);
      // Gone while it was being moved.
      final bar = await tester.startGesture(tester.getCenter(
          find.descendant(
              of: find.byType(ScrollPad),
              matching: find.byType(GestureDetector))));
      await tester.pump(const Duration(milliseconds: 600));
      expect(items.moving, isTrue);
      await tester.pumpWidget(const SizedBox());
      expect(items.moving, isFalse);
      await bar.up();
      expect(tester.takeException(), isNull);
    });

    testWidgets('sideways and upright each have their own', (tester) async {
      await show(tester);
      items.remove('mic');
      expect(binding.options['phone-screen-items'], contains('mic'));
      await tester.pumpWidget(const SizedBox());
      await show(tester, size: const Size(1080, 2400));
      expect(find.byType(MicButton), findsOneWidget);
    });
  });

  group('desktop pictures', () {
    final p = DesktopPictures.shared;
    Uint8List picture(int v) => Uint8List(200 * 100 * 4)
      ..fillRange(0, 200 * 100 * 4, v);
    Future<ui.Image> image() async {
      final r = ui.PictureRecorder();
      Canvas(r).drawColor(Colors.red, BlendMode.src);
      return r.endRecording().toImageSync(200, 100);
    }

    setUp(p.clear);
    tearDown(p.clear);

    testWidgets('the one we go to shows until its own picture is here',
        (tester) async {
      final a = await image();
      p.told(0, 3);
      p.shown(p.came(picture(10)));
      p.leave(a, 0, 1, 3, sure: true);
      expect(p.cover, isNull, reason: 'never been there');
      expect(p.label, (1, 3));
      p.told(1, 3);
      p.shown(p.came(picture(200)));
      expect(p.label, isNotNull);
      await tester.pump(const Duration(seconds: 1));
      expect(p.label, isNull);

      p.leave(a, 1, 0, 3, sure: true);
      expect(p.cover, isNotNull);
      // One that was still on its way from the desktop we left.
      p.shown(p.came(picture(203)));
      p.told(0, 3);
      expect(p.cover, isNotNull);
      p.shown(p.came(picture(10)));
      expect(p.cover, isNull);
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('one passed on the way, or a film, is not the new one',
        (tester) async {
      final a = await image();
      void see(int v) => p.shown(p.came(picture(v)));
      p.told(0, 3);
      see(10);
      for (final (from, to, v) in [(0, 1, 100), (1, 2, 200), (2, 1, 100), (1, 0, 10)]) {
        p.leave(a, from, to, 3, sure: true);
        p.told(to, 3);
        see(v);
        expect(p.seen, to);
      }
      p.leave(a, 0, 1, 3, sure: true);
      p.leave(a, 1, 2, 3, sure: false);
      see(100);
      p.told(1, 3);
      p.told(2, 3);
      expect(p.cover, isNotNull);
      see(40);
      expect(p.cover, isNotNull);
      see(200);
      expect(p.cover, isNull);
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('it never stays when the Mac did not switch', (tester) async {
      final a = await image();
      p.told(0, 2);
      p.leave(a, 0, 1, 2, sure: true);
      p.leave(a, 1, 0, 2, sure: false);
      expect(p.cover, isNotNull);
      await tester.pump(const Duration(seconds: 3));
      expect(p.cover, isNull);
      await tester.pump(const Duration(seconds: 1));
    });
  });

  testWidgets('mouse speed is set in the panel, and kept', (tester) async {
    await show(tester);
    await tester.tap(find.text('Mouse'));
    await tester.pumpAndSettle();
    expect(find.text('Mouse speed: 1.5×'), findsOneWidget);
    await tester.drag(find.byType(Slider).first, const Offset(400, 0));
    await tester.pump();
    expect(PointerSpeed.speed, PointerSpeed.fastest);
    await tester.tap(find.byType(Switch));
    await tester.pump();
    expect(PointerSpeed.boost, isFalse);
    await tester.drag(find.byType(Slider).last, const Offset(-400, 0));
    await tester.pump();
    expect(PointerSpeed.stick, PointerSpeed.stickSlowest);
  });

  testWidgets('speed choices: ready mixes and own ones', (tester) async {
    final sizes = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('earshot_link'), (c) async {
      if (c.method == 'fast') sizes.add(c.arguments['size']);
      return null;
    });
    final lane = FastLane.shared, session = const Uuid().v4obj();
    binding.options.remove('phone-picture');
    binding.pictures.clear();
    lane.attach(session, () => null);
    addTearDown(() {
      lane.detach(session);
      lane.picture = null;
      binding.options.remove('phone-picture');
    });
    await show(tester);
    await tester.tap(find.text('Fast mode'));
    await tester.pumpAndSettle();
    expect(find.text('Measuring…'), findsOneWidget);
    await tester.tap(find.text('Details'));
    await tester.pump();
    // Sizes need Earshot; the rest doesn't.
    await tester.tap(find.text('Small'));
    expect(lane.picture, isNull);
    lane.told({'control': 'on'});
    await tester.pump();
    await tester.tap(find.text('Fastest'));
    await tester.pump();
    expect(lane.picture, Picture.fastest);
    await tester.tap(find.text('Medium'));
    await tester.ensureVisible(find.text('90'));
    await tester.tap(find.text('90'));
    await tester.pump();
    expect(lane.picture, const Picture('medium', 12, 90));
    expect(binding.options['phone-picture'], 'medium,12,90');
    expect(sizes, ['small', 'medium', 'medium']);
    expect(binding.pictures, ['quality 12', 'fps 60', 'fps 90']);
    // Quality goes out once, when the slider is let go.
    binding.pictures.clear();
    await tester.ensureVisible(find.byType(Slider));
    final slide =
        await tester.startGesture(tester.getCenter(find.byType(Slider)));
    await slide.moveBy(const Offset(30, 0));
    await tester.pump();
    await slide.moveBy(const Offset(400, 0));
    await tester.pump();
    expect(binding.pictures, isEmpty);
    await slide.up();
    await tester.pump();
    expect(binding.pictures, ['quality 100']);
    // Only what the Mac can do is offered.
    expect(find.text('H264'), findsNothing);
    await tester.ensureVisible(find.text('VP8'));
    await tester.tap(find.text('VP8'));
    await tester.pump();
    expect(binding.pictures, ['quality 100', 'encoder vp8']);
    await tester.ensureVisible(find.text('Off, a bit lighter'));
    await tester.tap(find.text('Off, a bit lighter'));
    await tester.tap(find.text('Off, a bit lighter'));
    await tester.pump();
    expect(binding.options['disable-audio'], 'Y');
    // Realtime brings the fast lane back.
    await tester.tap(find.text('With the picture'));
    expect(lane.on, isFalse);
    await tester.ensureVisible(find.text('Realtime'));
    await tester.tap(find.text('Realtime'));
    await tester.pump();
    expect(lane.on, isTrue);
    expect(lane.picture, const Picture('small', 10, 120));
    await tester.tap(find.text('Details')); // closed again for the next test
    await tester.pump();
    expect(find.byType(Slider), findsNothing);
  });

  testWidgets('the panel asks for the fast lane, then shows it on',
      (tester) async {
    final asked = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('earshot_link'), (c) async {
      asked.add(c.method);
      return c.method == 'askControl' ? '482193' : null;
    });
    addTearDown(FastLane.shared.lost);
    Color? bolt() => tester.widget<Icon>(find.byIcon(Icons.bolt)).color;
    await show(tester);
    await tester.tap(find.text('Fast lane'));
    expect(asked, isEmpty);
    FastLane.shared.told({'control': 'ask'});
    await tester.pump();
    await tester.tap(find.text('Fast lane'));
    await tester.pump();
    expect(asked, ['askControl']);
    expect(find.text('482193'), findsOneWidget);
    FastLane.shared.told({'control': 'on'});
    await tester.pump();
    expect(bolt(), Colors.lightGreenAccent);
  });

  group('camera and Listen', () {
    const ch = MethodChannel('earshot_link');
    final room = MacRoom.shared, lane = FastLane.shared;
    final sent = <String>[];
    var last = 0, time = DateTime(2026);

    Future<void> start(WidgetTester tester) async {
      sent.clear();
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(ch,
          (c) async {
        if (c.method == 'room') {
          final a = c.arguments;
          last = a['n'];
          sent.add('${a['camera']},${a['mic']} after ${a['stops']}');
        }
        return null;
      });
      room.now = () => time;
      addTearDown(() {
        room.off();
        room.now = DateTime.now;
        lane.lost();
      });
      await show(tester);
    }

    void control(String state, {int stops = 1}) {
      lane.told({'control': state});
      room.controlTold(stops);
    }

    void answer(String camera, String mic, {int? to, int stops = 1}) => room
        .told({'camera': camera, 'mic': mic, 'n': to ?? last, 'stops': stops});

    Future<void> tap(WidgetTester tester, Finder f) async {
      await tester.pump();
      await tester.ensureVisible(f);
      await tester.tap(f);
      await tester.pump();
    }

    testWidgets('only for an allowed phone',
        (tester) async {
      await start(tester);
      await tap(tester, find.text('Camera'));
      await tap(tester, find.text('Listen'));
      expect(sent, isEmpty, reason: 'this phone is not allowed yet');

      control('on');
      await tap(tester, find.text('Camera'));
      expect(sent, ['true,false after 1']);
      expect(find.text('Starting the camera…'), findsOneWidget);
      answer('ask', 'off');
      await tester.pump();
      expect(find.text('Click Allow on the Mac'), findsOneWidget);

      await tap(tester, find.text('Listen'));
      expect(sent.last, 'true,true after 1');
      await tap(tester, find.bySemanticsLabel('Turn off the camera'));
      expect(sent.last, 'false,true after 1');

      // Leaving the page.
      room.off();
      expect(sent.last, 'false,false after 1');
      // No longer allowed.
      room.toggleMic();
      control('ask');
      expect(room.mic, false);
      expect(sent.last, 'false,false after 1');
    });

    testWidgets('a late answer never leaves the camera on unseen',
        (tester) async {
      await start(tester);
      control('on');
      room.toggleMic();
      final first = last;
      room.toggleCamera();
      answer('off', 'on', to: first);
      expect(room.camera, true);
      expect(sent.last, 'true,true after 1');
      room.toggleCamera();
      answer('on', 'on', to: last - 1);
      expect(room.camera, false);
    });

    testWidgets('comes back after a hiccup, not after a longer loss',
        (tester) async {
      await start(tester);
      control('on');
      room.toggleCamera();
      room.toggleMic();
      answer('on', 'on');
      void drop({Duration ago = Duration.zero}) {
        lane.lost();
        room.lost(ago);
      }

      drop();
      time = time.add(const Duration(seconds: 5));
      // Switched off meanwhile: the other one still comes back.
      room.toggleCamera();
      sent.clear();
      control('on');
      expect(sent, ['false,true after 1']);

      // Losing it again and again doesn't start the 30 s anew.
      for (var i = 0; i < 4; i++) {
        drop();
        time = time.add(const Duration(seconds: 10));
      }
      control('on');
      expect(room.mic, false);
      expect(sent.last, 'false,false after 1');

      // The phone slept: what counts is when the Mac was last heard.
      room.toggleMic();
      drop(ago: const Duration(hours: 1));
      control('on');
      expect(room.mic, false);

      // Never back: off by itself.
      room.toggleMic();
      drop();
      await tester.pump(const Duration(seconds: 31));
      expect(room.mic, false);

      // Turned off on the Mac while the link was down.
      control('on');
      room.toggleMic();
      drop();
      control('on', stops: 2);
      expect(room.mic, false);
      // A new tap works.
      room.toggleMic();
      expect(sent.last, 'false,true after 2');
      room.off();
    });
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
    MacDesktops.shared.told(0, 3);
    addTearDown(MacDesktops.shared.unknown);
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
    await tester.tap(find.byIcon(Icons.chevron_right));
    await tester.pumpAndSettle();
    final lane = FastLane.shared, speed = const Uuid().v4obj();
    lane.attach(speed, () => null);
    lane.told({'control': 'on'});
    lane.setPicture(Picture.fast);
    await tester.tap(find.text('Fast mode'));
    await tester.pumpAndSettle();
    ffi.qualityMonitorModel.updateQualityStatus({'delay': '84'});
    await tester.pump();
    await tester.tapAt(const Offset(900, 20));
    await tester.pumpAndSettle();
    // The card by itself: a dialog isn't in these pictures.
    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(fontFamily: 'Roboto'),
      home: RepaintBoundary(
        key: key,
        child: Container(
          color: const Color(0xFF909098),
          alignment: Alignment.centerLeft,
          padding: const EdgeInsets.fromLTRB(SidePanel.width, 8, 8, 8),
          child: SpeedChoices(ffi: ffi),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    await save('speed');
    await tester.tap(find.text('Details'));
    await tester.pumpAndSettle();
    await save('speed-details');
    await tester.drag(
        find.byType(SingleChildScrollView), const Offset(0, -600));
    await tester.pumpAndSettle();
    await save('speed-details-end');
    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(fontFamily: 'Roboto'),
      home: RepaintBoundary(
        key: key,
        child: Container(
          color: const Color(0xFF909098),
          alignment: Alignment.centerLeft,
          padding: const EdgeInsets.fromLTRB(SidePanel.width, 8, 8, 8),
          child: const PointerChoices(),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    await save('mouse');
    await tester.pumpWidget(const SizedBox());
    binding.options['phone-side-panel-closed'] = 'Y';
    binding.options['phone-screen-items'] =
        '{"copy":{"x":0.3,"y":0.3,"s":1.4,"o":1},"spotlight":{"x":0.4,"y":0.6,"s":1,"o":0.5}}';
    await show(tester, shot: key);
    await save('own-screen');
    ScreenItems.shared.edit();
    await tester.pumpAndSettle();
    await save('own-edit');
    await tester.tap(find.byKey(const ValueKey('frame-copy')));
    await tester.pumpAndSettle();
    await save('own-selected');
    await tester.tap(find.text('Add buttons'));
    await tester.pumpAndSettle();
    await save('own-add');
    ScreenItems.shared.finish();
    binding.options.remove('phone-side-panel-closed');
    binding.options.remove('phone-screen-items');
    await tester.pumpWidget(const SizedBox());
    await show(tester, shot: key);
    await tester.tapAt(const Offset(700, 200));
    await tester.pumpAndSettle();
    lane.detach(speed);
    lane.picture = null;
    // With a camera picture, both on.
    FastLane.shared.told({'control': 'on'});
    addTearDown(FastLane.shared.lost);
    addTearDown(MacRoom.shared.off);
    MacRoom.shared.toggleCamera();
    MacRoom.shared.toggleMic();
    await tester.runAsync(() async => MacRoom.shared.show(
        await File('$dir/camera.jpg').readAsBytes()));
    await tester.pump();
    await save('camera');
    MacRoom.shared.off();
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
    binding.options['phone-keyboard-place'] = 'floating';
    await tester.pumpWidget(const SizedBox());
    await show(tester,
        shot: key, keyboard: true, size: const Size(1080, 2400));
    await save('keyboard-upright');
  }, skip: dir == null);
}
