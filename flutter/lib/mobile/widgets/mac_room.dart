import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/mobile/widgets/dictation.dart';
import 'package:flutter_hbb/mobile/widgets/fast_lane.dart';

/// The Mac's camera and microphone, sent by Earshot. Both start off and go off with the
/// connection; only a phone allowed for the fast lane may use them.
class MacRoom extends ChangeNotifier with WidgetsBindingObserver {
  static final MacRoom shared = MacRoom._();
  MacRoom._() {
    WidgetsBinding.instance.addObserver(this);
    PhoneDictation.shared.addListener(_dictation);
  }

  static const _ch = MethodChannel('earshot_link');

  /// Switched on here.
  bool camera = false, mic = false;

  /// What the Mac says: off, ask (macOS is asking there), starting, on, denied or none.
  String cameraState = 'off', micState = 'off';

  /// The latest camera picture.
  ui.Image? picture;
  bool _decoding = false;

  /// The link is down with something on: back soon, it goes on again by itself.
  DateTime? _lostAt;
  Timer? _giveUp;
  static const _hiccup = Duration(seconds: 30);

  /// Requests are numbered, so that a late answer to an older one isn't believed.
  int _request = 0;

  /// The Mac's count of times this was turned off there. A request with an old count is
  /// refused, so it can't undo that.
  int _stops = 0;

  @visibleForTesting
  DateTime Function() now = DateTime.now;

  void toggleCamera() => _switch(cameraOn: !camera, micOn: mic);
  void toggleMic() => _switch(cameraOn: camera, micOn: !mic);

  void _switch({required bool cameraOn, required bool micOn}) {
    final more = (cameraOn && !camera) || (micOn && !mic);
    if (more) {
      final control = FastLane.shared.control;
      if (control == 'ask') {
        // Shows the number to compare; then the button works.
        FastLane.shared.ask();
        return;
      }
      if (control != 'on') {
        showToast('Earshot on the Mac is not connected');
        return;
      }
    }
    camera = cameraOn;
    mic = micOn;
    if (!camera && !mic) _found();
    if (!camera) {
      cameraState = 'off';
      _drop();
    } else if (cameraState != 'on') {
      cameraState = 'starting';
    }
    if (!mic) {
      micState = 'off';
    } else if (micState != 'on') {
      micState = 'starting';
    }
    _send();
    notifyListeners();
  }

  void _send() {
    _ch.invokeMethod('room',
        {'camera': camera, 'mic': mic, 'n': ++_request, 'stops': _stops});
  }

  void _found() {
    _lostAt = null;
    _giveUp?.cancel();
    _giveUp = null;
  }

  void told(Map<String, dynamic> j) {
    if ((j['n'] as num?)?.toInt() != _request) return;
    _stops = (j['stops'] as num?)?.toInt() ?? 0;
    var ended = false;
    if (camera) {
      cameraState = j['camera'] as String? ?? 'off';
      if (_ended(cameraState, 'camera')) {
        ended = true;
        camera = false;
        cameraState = 'off';
        _drop();
      }
    }
    if (mic) {
      final was = micState;
      micState = j['mic'] as String? ?? 'off';
      if (_ended(micState, 'microphone')) {
        ended = true;
        mic = false;
        micState = 'off';
      } else if (micState == 'ask' && was != 'ask') {
        showToast('Click Allow on the Mac to hear its microphone');
      }
    }
    // What shows as off here must be off there, and the phone's player too.
    if (ended) _send();
    notifyListeners();
  }

  bool _ended(String state, String what) {
    switch (state) {
      case 'off':
        showToast('The $what was turned off on the Mac');
      case 'denied':
        showToast('Switch on Earshot on the Mac in System Settings > '
            'Privacy & Security > ${what == 'camera' ? 'Camera' : 'Microphone'}');
      case 'none':
        showToast('The Mac has no working $what (is its lid closed?)');
      default:
        return false;
    }
    return true;
  }

  Future<void> show(Uint8List jpeg) async {
    if (!camera || _decoding) return;
    _decoding = true;
    try {
      final codec = await ui.instantiateImageCodec(jpeg);
      final image = (await codec.getNextFrame()).image;
      codec.dispose();
      if (camera) {
        _drop();
        picture = image;
        notifyListeners();
      } else {
        image.dispose();
      }
    } catch (_) {
      // A bad picture: the next one comes in a moment.
    } finally {
      _decoding = false;
    }
  }

  void _drop() {
    picture?.dispose();
    picture = null;
  }

  /// The link dropped; the Mac was last heard `ago`.
  void lost(Duration ago) {
    if (!camera && !mic) return;
    _lostAt ??= now().subtract(ago);
    _giveUp ??= Timer(ago < _hiccup ? _hiccup - ago : Duration.zero, off);
    // An old picture mustn't pass for a live one.
    _drop();
    if (camera) cameraState = 'starting';
    if (mic) micState = 'starting';
    notifyListeners();
  }

  /// The link is up (again) and the Mac said whether this phone may control it.
  void controlTold(int stops) {
    final at = _lostAt;
    // Turned off on the Mac while the link was down: that stands.
    final stopped = stops != _stops;
    _stops = stops;
    if (FastLane.shared.control != 'on') {
      off();
    } else if (at != null) {
      if (stopped || now().difference(at) >= _hiccup) {
        off();
      } else {
        _found();
        _send();
      }
    }
  }

  /// The page is gone.
  void off() {
    _found();
    if (!camera && !mic) return;
    camera = mic = false;
    cameraState = micState = 'off';
    _drop();
    _send();
    notifyListeners();
  }

  /// Nobody is looking: the Mac's camera needn't run. Listening goes on.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused && camera) toggleCamera();
  }

  /// The phone's own microphone would hear the Mac's and type it.
  bool _muted = false;
  void _dictation() {
    final on = PhoneDictation.shared.on;
    if (on == _muted) return;
    _muted = on;
    _ch.invokeMethod('muteMic', {'on': on});
  }
}

/// Round see-through button to hear the Mac's microphone, for when the panel is closed.
class ListenButton extends StatelessWidget {
  const ListenButton({Key? key}) : super(key: key);

  static const double size = 44;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: Listenable.merge([MacRoom.shared, FastLane.shared]),
        builder: (context, _) {
          final r = MacRoom.shared;
          final can = r.mic || FastLane.shared.control != 'off';
          return Semantics(
            button: true,
            label: r.mic ? 'Stop listening' : 'Listen to the Mac',
            excludeSemantics: true,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                HapticFeedback.selectionClick();
                r.toggleMic();
              },
              child: Container(
                width: size,
                height: size,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: r.mic
                      ? Colors.green.withOpacity(0.75)
                      : Colors.black.withOpacity(0.45),
                  border: Border.all(color: Colors.white38),
                ),
                child: Icon(r.mic ? Icons.hearing : Icons.hearing_disabled,
                    size: 22, color: can ? Colors.white : Colors.white38),
              ),
            ),
          );
        },
      );
}

/// The Mac's camera in a small window over its screen: drag it anywhere, tap it to make
/// it bigger or smaller. Fills its parent but takes only the touches on the window.
class CameraWindow extends StatefulWidget {
  const CameraWindow({Key? key}) : super(key: key);

  @override
  State<CameraWindow> createState() => _CameraWindowState();
}

class _CameraWindowState extends State<CameraWindow> {
  /// Where it sits in the free space, 0 to 1 each way. Kept while the app runs.
  static Offset _at = const Offset(0.82, 0.04);
  static bool _big = false;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: MacRoom.shared,
        builder: (context, _) {
          final r = MacRoom.shared;
          if (!r.camera) return const SizedBox.shrink();
          return LayoutBuilder(builder: (context, box) {
            final width = (_big ? 340.0 : 200.0).clamp(0.0, box.maxWidth);
            final height = width * 9 / 16;
            final free = Size((box.maxWidth - width).clamp(1, double.infinity),
                (box.maxHeight - height).clamp(1, double.infinity));
            return Stack(children: [
              Positioned(
                left: _at.dx * free.width,
                top: _at.dy * free.height,
                width: width,
                height: height,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => setState(() => _big = !_big),
                  onPanUpdate: (d) => setState(() => _at = Offset(
                      (_at.dx + d.delta.dx / free.width).clamp(0.0, 1.0),
                      (_at.dy + d.delta.dy / free.height).clamp(0.0, 1.0))),
                  child: _window(r),
                ),
              ),
            ]);
          });
        },
      );

  Widget _window(MacRoom r) => Container(
        decoration: BoxDecoration(
          color: Colors.black.withOpacity(0.8),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: Colors.white38),
        ),
        clipBehavior: Clip.antiAlias,
        child: Stack(fit: StackFit.expand, children: [
          if (r.picture != null)
            Semantics(
              label: 'Mac camera',
              child: RawImage(image: r.picture, fit: BoxFit.cover),
            )
          else
            Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Text(
                  r.cameraState == 'ask'
                      ? 'Click Allow on the Mac'
                      : 'Starting the camera…',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                      fontSize: 13,
                      color: Colors.white70,
                      decoration: TextDecoration.none),
                ),
              ),
            ),
          Positioned(
            top: 0,
            right: 0,
            child: Semantics(
              container: true,
              button: true,
              label: 'Turn off the camera',
              excludeSemantics: true,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: r.toggleCamera,
                child: Container(
                  width: 40,
                  height: 40,
                  alignment: Alignment.center,
                  child: Container(
                    width: 26,
                    height: 26,
                    decoration: const BoxDecoration(
                        shape: BoxShape.circle, color: Colors.black54),
                    child: const Icon(Icons.close,
                        size: 18, color: Colors.white),
                  ),
                ),
              ),
            ),
          ),
        ]),
      );
}
