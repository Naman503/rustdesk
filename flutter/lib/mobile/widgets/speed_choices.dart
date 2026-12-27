import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/mobile/widgets/fast_lane.dart';
import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_hbb/models/platform_model.dart';

/// Fast mode's choices in a small see-through card, with the Mac's picture still in view:
/// ready mixes of speed and sharpness, or one's own under Details. Each works at once.
Future<void> showSpeedChoices(BuildContext context, FFI ffi, double left) =>
    showDialog(
      context: context,
      barrierColor: Colors.transparent,
      builder: (_) => Align(
        alignment: Alignment.centerLeft,
        child: Padding(
          padding: EdgeInsets.fromLTRB(left, 8, 8, 8),
          child: SpeedChoices(ffi: ffi),
        ),
      ),
    );

class SpeedChoices extends StatefulWidget {
  final FFI ffi;
  const SpeedChoices({Key? key, required this.ffi}) : super(key: key);

  @override
  State<SpeedChoices> createState() => _SpeedChoicesState();
}

const _kNoSound = 'disable-audio';

class _SpeedChoicesState extends State<SpeedChoices> {
  static bool _details = false;

  FFI get ffi => widget.ffi;

  /// Ways to pack the picture that both the Mac and this phone know.
  List<(String, String)> _packings = const [];
  String _packing = 'auto';
  late bool _sound = !bind.sessionGetToggleOptionSync(
      sessionId: ffi.sessionId, arg: _kNoSound);

  /// While the finger is on the slider.
  double? _sliding;

  @override
  void initState() {
    super.initState();
    _askPackings();
  }

  Future<void> _askPackings() async {
    try {
      final can = jsonDecode(
          await bind.sessionAlternativeCodecs(sessionId: ffi.sessionId)) as Map;
      final now = await bind.sessionGetOption(
          sessionId: ffi.sessionId, arg: kOptionCodecPreference);
      if (!mounted) return;
      setState(() {
        _packing = now == null || now.isEmpty ? 'auto' : now;
        _packings = [
          ('Auto', 'auto'),
          for (final (label, name) in const [
            ('H265', 'h265'),
            ('H264', 'h264'),
            ('VP8', 'vp8'),
            ('VP9', 'vp9'),
            ('AV1', 'av1'),
          ])
            if (name == 'vp9' || can[name] == true) (label, name),
        ];
      });
    } catch (e) {
      debugPrint('Encoders: $e');
    }
  }

  Future<void> _pack(String name) async {
    setState(() => _packing = name);
    await bind.sessionPeerOption(
        sessionId: ffi.sessionId, name: kOptionCodecPreference, value: name);
    await bind.sessionChangePreferCodec(sessionId: ffi.sessionId);
  }

  Future<void> _setSound(bool v) async {
    if (v == _sound) return;
    setState(() => _sound = v);
    await bind.sessionToggleOption(sessionId: ffi.sessionId, value: _kNoSound);
  }

  void _mix(Picture mix) {
    final lane = FastLane.shared;
    lane.setPicture(mix);
    // Taps that wait behind the picture would undo it.
    if (mix == Picture.realtime && !lane.wanted) lane.setWanted(true);
  }

  static const _mixes = [
    ('Sharp', Picture.sharp),
    ('Balanced', Picture.balanced),
    ('Fast', Picture.fast),
    ('Fastest', Picture.fastest),
    ('Realtime', Picture.realtime),
  ];

  Widget _choice(String label, bool on, VoidCallback? onTap) => Expanded(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2),
          child: Material(
            color: on
                ? Colors.lightGreenAccent.withOpacity(0.25)
                : Colors.white.withOpacity(0.08),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
              side: BorderSide(
                  color: on ? Colors.lightGreenAccent : Colors.transparent),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onTap,
              child: Semantics(
                selected: on,
                button: true,
                child: SizedBox(
                  height: 38,
                  child: Center(
                    child: Text(label,
                        maxLines: 1,
                        softWrap: false,
                        textScaler: TextScaler.noScaling,
                        style: TextStyle(
                            fontSize: 11.5,
                            color:
                                onTap == null ? Colors.white38 : Colors.white)),
                  ),
                ),
              ),
            ),
          ),
        ),
      );

  Widget _row(String title, List<Widget> choices) => Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 3),
            child: Text(title,
                textScaler: TextScaler.noScaling,
                style: const TextStyle(fontSize: 11, color: Colors.white70)),
          ),
          Row(children: choices),
        ]),
      );

  Widget _quality(Picture? p, void Function(int) set) {
    const most = 100;
    final v = (_sliding ?? (p?.quality ?? 33).toDouble())
        .clamp(Picture.lowest.toDouble(), most.toDouble());
    return Padding(
      padding: const EdgeInsets.only(top: 8, left: 4),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Quality: ${v.round()}',
            textScaler: TextScaler.noScaling,
            style: const TextStyle(fontSize: 11, color: Colors.white70)),
        SizedBox(
          height: 36,
          child: Row(children: [
            const Text('Fast',
                textScaler: TextScaler.noScaling,
                style: TextStyle(fontSize: 11, color: Colors.white70)),
            Expanded(
              child: SliderTheme(
                data: const SliderThemeData(
                  trackHeight: 3,
                  activeTrackColor: Colors.lightGreenAccent,
                  inactiveTrackColor: Colors.white24,
                  thumbColor: Colors.white,
                  overlayShape: RoundSliderOverlayShape(overlayRadius: 16),
                ),
                child: Slider(
                  min: Picture.lowest.toDouble(),
                  max: most.toDouble(),
                  value: v,
                  onChanged: (x) => setState(() => _sliding = x),
                  // Once, when let go: each change makes the Mac start over.
                  onChangeEnd: (x) {
                    setState(() => _sliding = null);
                    set(x.round());
                  },
                ),
              ),
            ),
            const Text('Sharp',
                textScaler: TextScaler.noScaling,
                style: TextStyle(fontSize: 11, color: Colors.white70)),
          ]),
        ),
      ]),
    );
  }

  /// What it is really like at this moment.
  Widget _now() => AnimatedBuilder(
        animation: ffi.qualityMonitorModel,
        builder: (context, _) {
          final d = ffi.qualityMonitorModel.data;
          final ms = int.tryParse(d.delay ?? '');
          final more = [
            if ((d.speed ?? '').isNotEmpty) d.speed!,
            if ((d.codecFormat ?? '').isNotEmpty) d.codecFormat!,
          ].join(', ');
          return Text(
            ms == null
                ? 'Measuring…'
                : 'Now: $ms ms delay, ${d.fps ?? 0} pictures a second'
                    '${_details && more.isNotEmpty ? '\n$more' : ''}',
            textScaler: TextScaler.noScaling,
            style: TextStyle(
                fontSize: 12,
                color: ms == null
                    ? Colors.white70
                    : ms < 100
                        ? Colors.lightGreenAccent
                        : ms < 250
                            ? Colors.amberAccent
                            : Colors.redAccent),
          );
        },
      );

  @override
  Widget build(BuildContext context) => Container(
        width: 360,
        decoration: BoxDecoration(
          color: Colors.black.withOpacity(0.72),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: Colors.white24),
        ),
        clipBehavior: Clip.antiAlias,
        child: Material(
          type: MaterialType.transparency,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(8, 10, 8, 10),
            child: AnimatedBuilder(
              animation: FastLane.shared,
              builder: (context, _) {
                final lane = FastLane.shared;
                final p = lane.picture;
                // Starting one's own mix from what RustDesk does by itself.
                void change({String? size, int? quality, int? fps}) =>
                    lane.setPicture(
                        (lane.picture ?? const Picture('full', 33, 30))
                            .copyWith(size: size, quality: quality, fps: fps));
                final sizes = lane.control == 'on';
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(left: 4),
                      child: _now(),
                    ),
                    _row('Ready mixes', [
                      for (final (label, mix) in _mixes)
                        _choice(label, p == mix, () => _mix(mix)),
                    ]),
                    InkWell(
                      onTap: () => setState(() => _details = !_details),
                      child: SizedBox(
                        height: 40,
                        child: Row(children: [
                          const SizedBox(width: 4),
                          const Expanded(
                            child: Text('Details',
                                textScaler: TextScaler.noScaling,
                                style: TextStyle(
                                    fontSize: 13, color: Colors.white)),
                          ),
                          Icon(_details ? Icons.expand_less : Icons.expand_more,
                              color: Colors.white70),
                        ]),
                      ),
                    ),
                    if (_details) ...[
                      _row(
                          sizes
                              ? 'Picture size'
                              : 'Picture size (needs Fast lane)',
                          [
                            for (final (label, size) in const [
                              ('Full', 'full'),
                              ('Medium', 'medium'),
                              ('Small', 'small'),
                            ])
                              _choice(label, p?.size == size,
                                  sizes ? () => change(size: size) : null),
                          ]),
                      _quality(p, (q) => change(quality: q)),
                      _row('Pictures a second, at most', [
                        for (final n in const [15, 30, 60, 90, 120])
                          _choice('$n', p?.fps == n, () => change(fps: n)),
                      ]),
                      if (_packings.length > 1)
                        _row('Encoder', [
                          for (final (label, name) in _packings)
                            _choice(label, _packing == name, () => _pack(name)),
                        ]),
                      _row('Taps and keys', [
                        _choice('Ahead of the picture', lane.on,
                            sizes ? () => lane.setWanted(true) : null),
                        _choice('With the picture', !lane.on,
                            sizes ? () => lane.setWanted(false) : null),
                      ]),
                      _row("The Mac's other sounds", [
                        _choice('On', _sound, () => _setSound(true)),
                        _choice('Off, a bit lighter', !_sound,
                            () => _setSound(false)),
                      ]),
                    ],
                  ],
                );
              },
            ),
          ),
        ),
      );
}
