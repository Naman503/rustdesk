import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/generated_bridge.dart';
import 'package:flutter_hbb/mobile/widgets/edge_scroll_strip.dart';
import 'package:flutter_hbb/mobile/widgets/side_panel.dart';
import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uuid/uuid.dart';

class _Binding extends Fake implements RustdeskImpl {
  final options = <String, String>{};
  final keys = <String>[];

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
      name,
    ].join('+'));
  }
}

class _Canvas extends Fake implements CanvasModel {
  @override
  double mobileLeftInset = 0;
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

  Future<void> show(WidgetTester tester, {GlobalKey? shot}) async {
    // The phone in landscape: 2400x1080 at 396 dpi.
    tester.view.physicalSize = const Size(2400, 1080);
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
          Positioned(
            right: EdgeScrollStrip.width,
            bottom: 0,
            width: EdgeDesktopStrip.width,
            height: EdgeDesktopStrip.height,
            child: EdgeDesktopStrip(ffi: ffi),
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
  }, skip: dir == null);
}
