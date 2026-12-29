import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/mobile/widgets/desktop_buttons.dart';
import 'package:flutter_hbb/mobile/widgets/fast_lane.dart';
import 'package:flutter_hbb/mobile/widgets/mac_room.dart';
import 'package:flutter_hbb/models/model.dart';

/// Earshot's voice straight from the Mac (EarshotLink.kt plays it), and the word
/// highlight drawn here, timed to what the phone is playing.
class EarshotLink extends ChangeNotifier {
  static final EarshotLink shared = EarshotLink._();
  EarshotLink._() {
    _ch.setMethodCallHandler(_onCall);
  }

  static const _ch = MethodChannel('earshot_link');

  bool connected = false;
  /// Where Earshot is heard while the phone is connected: 'phone' or 'mac'.
  String audioFrom = 'phone';
  /// What Earshot is doing: idle, preparing, speaking or paused.
  String reading = 'idle';
  double screenW = 0, screenH = 0;

  /// Box to light now (Mac screen points, top-left origin), or null.
  Rect? current;
  final List<(int, Rect)> _pending = [];
  int _lastPos = -1;
  Timer? _ticker;

  Object? _owner;

  /// Starts linking to Earshot on `host` (the Mac's address in a direct-IP session).
  /// `owner` is the page that asked; only it can disconnect (a new page may open
  /// before the old one closes).
  void connect(String host, Object owner) {
    final ip = host.split(':').first;
    if (!RegExp(r'^\d+\.\d+\.\d+\.\d+$').hasMatch(ip)) return;
    _owner = owner;
    // The page before may still be closing: nothing of it goes on here.
    MacRoom.shared.off();
    _ch.invokeMethod('connect', {'host': ip});
  }

  void disconnect(Object owner) {
    if (!identical(owner, _owner)) return;
    _owner = null;
    _ch.invokeMethod('disconnect');
    _reset();
    connected = false;
    reading = 'idle';
    MacDesktops.shared.unknown();
    MacRoom.shared.off();
    notifyListeners();
  }

  void setAudioFrom(String mode) {
    audioFrom = mode;
    _ch.invokeMethod('setMode', {'mode': mode});
    notifyListeners();
  }

  Future<dynamic> _onCall(MethodCall call) async {
    switch (call.method) {
      case 'hello':
        final j = jsonDecode(call.arguments as String) as Map<String, dynamic>;
        screenW = (j['screenW'] as num?)?.toDouble() ?? 0;
        screenH = (j['screenH'] as num?)?.toDouble() ?? 0;
        audioFrom = j['audioFrom'] as String? ?? audioFrom;
        connected = true;
        _reset();
        notifyListeners();
      case 'lost':
        connected = false;
        reading = 'idle';
        FastLane.shared.lost();
        MacDesktops.shared.unknown();
        MacRoom.shared
            .lost(Duration(milliseconds: (call.arguments as num).toInt()));
        _reset();
        notifyListeners();
      case 'screen':
        final j = jsonDecode(call.arguments as String) as Map<String, dynamic>;
        screenW = (j['screenW'] as num?)?.toDouble() ?? screenW;
        screenH = (j['screenH'] as num?)?.toDouble() ?? screenH;
        notifyListeners();
      case 'desktop':
        final j = jsonDecode(call.arguments as String) as Map<String, dynamic>;
        MacDesktops.shared.told((j['at'] as num?)?.toInt() ?? 0,
            (j['count'] as num?)?.toInt() ?? 0);
      case 'control':
        final j = jsonDecode(call.arguments as String) as Map<String, dynamic>;
        FastLane.shared.told(j);
        MacRoom.shared.controlTold((j['stops'] as num?)?.toInt() ?? 0);
      case 'reading':
        reading = (jsonDecode(call.arguments as String) as Map)['state']
                as String? ??
            'idle';
        notifyListeners();
      case 'room':
        MacRoom.shared.told(
            jsonDecode(call.arguments as String) as Map<String, dynamic>);
      case 'dark':
        FastLane.shared.darkTold(
            jsonDecode(call.arguments as String) as Map<String, dynamic>);
      case 'picture':
        MacRoom.shared.show(call.arguments as Uint8List);
      case 'mode':
        final j = jsonDecode(call.arguments as String) as Map<String, dynamic>;
        audioFrom = j['audioFrom'] as String? ?? audioFrom;
        notifyListeners();
      case 'word':
        final j = jsonDecode(call.arguments as String) as Map<String, dynamic>;
        double d(String k) => (j[k] as num?)?.toDouble() ?? 0;
        _pending.add(((j['pos'] as num).toInt(), Rect.fromLTWH(d('x'), d('y'), d('w'), d('h'))));
        _startTicker();
      case 'flush':
        _reset();
        notifyListeners();
    }
  }

  void _reset() {
    _pending.clear();
    current = null;
    _lastPos = -1;
    _ticker?.cancel();
    _ticker = null;
  }

  void _keepInView(Rect r) {
    final image = gFFI.imageModel.image;
    if (image == null || screenW <= 0) return;
    final px = image.width / screenW;
    gFFI.canvasModel.revealOnPhone(
        Rect.fromLTWH(r.left * px, r.top * px, r.width * px, r.height * px));
  }

  /// ~30 times a second while words wait: light the last one the playback has reached.
  void _startTicker() {
    _ticker ??= Timer.periodic(const Duration(milliseconds: 33), (_) async {
      int pos;
      try {
        pos = (await _ch.invokeMethod<int>('position')) ?? -1;
      } catch (_) {
        return;
      }
      if (pos < 0) return;
      Rect? next;
      while (_pending.isNotEmpty && _pending.first.$1 <= pos) {
        next = _pending.removeAt(0).$2;
        _lastPos = pos;
      }
      if (next != null && next != current) {
        current = next;
        _keepInView(next);
        notifyListeners();
      }
      // Nothing more to light and 2 s past the last word: the reading is over.
      if (_pending.isEmpty && current != null && _lastPos >= 0 && pos - _lastPos > 48000) {
        current = null;
        notifyListeners();
      }
      if (_pending.isEmpty && current == null) {
        _ticker?.cancel();
        _ticker = null;
      }
    });
  }
}

/// Draws Earshot's word highlight over the Mac picture.
class EarshotHighlight extends StatelessWidget {
  const EarshotHighlight({Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider.value(
      value: EarshotLink.shared,
      child: Consumer<EarshotLink>(builder: (context, link, _) {
        final rect = link.current;
        final image = Provider.of<ImageModel>(context).image;
        final c = Provider.of<CanvasModel>(context);
        if (rect == null || image == null || link.screenW <= 0) return const SizedBox.shrink();
        // Mac points → picture pixels → phone view (as ImagePaint draws the picture).
        final px = image.width / link.screenW;
        final s = c.scale;
        final adjust = c.getAdjustY();
        final r = Rect.fromLTWH(c.x + rect.left * px * s, c.y + adjust + rect.top * px * s,
            rect.width * px * s, rect.height * px * s).inflate(2);
        return IgnorePointer(
          child: CustomPaint(size: Size.infinite, painter: _HighlightPainter(r)),
        );
      }),
    );
  }
}

class _HighlightPainter extends CustomPainter {
  final Rect r;
  _HighlightPainter(this.r);

  @override
  void paint(Canvas canvas, Size size) {
    final rr = RRect.fromRectAndRadius(r, const Radius.circular(4));
    canvas.drawRRect(rr, Paint()..color = const Color(0x55FFD54F));
    canvas.drawRRect(rr, Paint()
      ..color = const Color(0xFFFFB300)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2);
  }

  @override
  bool shouldRepaint(_HighlightPainter old) => old.r != r;
}
