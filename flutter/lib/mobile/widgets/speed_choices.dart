import 'package:flutter/material.dart';
import 'package:flutter_hbb/mobile/widgets/fast_lane.dart';
import 'package:flutter_hbb/models/model.dart';

/// Fast mode's choices in a small see-through card, with the Mac's picture still in view:
/// four ready mixes of speed and sharpness, or one's own. Each works at once.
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

class SpeedChoices extends StatelessWidget {
  final FFI ffi;
  const SpeedChoices({Key? key, required this.ffi}) : super(key: key);

  static const _mixes = [
    ('Sharp', Picture.sharp),
    ('Balanced', Picture.balanced),
    ('Fast', Picture.fast),
    ('Fastest', Picture.fastest),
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
                            fontSize: 12,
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

  /// What it is really like at this moment.
  Widget _now() => AnimatedBuilder(
        animation: ffi.qualityMonitorModel,
        builder: (context, _) {
          final d = ffi.qualityMonitorModel.data;
          final ms = int.tryParse(d.delay ?? '');
          return Text(
            ms == null
                ? 'Measuring…'
                : 'Now: $ms ms delay, ${d.fps ?? 0} pictures a second',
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
        width: 330,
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
                    lane.setPicture((lane.picture ??
                            const Picture('full', 33, 30))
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
                        _choice(label, p == mix, () => lane.setPicture(mix)),
                    ]),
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
                            _choice(
                                label,
                                p?.size == size,
                                sizes
                                    ? () => change(size: size)
                                    : null),
                        ]),
                    _row('Quality', [
                      for (final (label, q) in const [
                        ('Best', 50),
                        ('Good', 33),
                        ('Light', 25),
                        ('Lowest', 12),
                      ])
                        _choice(label, p?.quality == q,
                            () => change(quality: q)),
                    ]),
                    _row('Pictures a second, at most', [
                      for (final n in const [15, 30, 60])
                        _choice('$n', p?.fps == n,
                            () => change(fps: n)),
                    ]),
                  ],
                );
              },
            ),
          ),
        ),
      );
}
