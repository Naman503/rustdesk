import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_hbb/models/platform_model.dart';

/// How far the Mac's pointer goes for a finger's slide in Pointer mode. As on a laptop's
/// trackpad, a slow slide is fine and a quick one goes far.
class PointerSpeed {
  static const _kSpeedOption = 'phone-pointer-speed';
  static const _kSteadyOption = 'phone-pointer-steady';
  static const _kStickOption = 'phone-move-stick-speed';

  static const slowest = 0.5, fastest = 4.0, usual = 1.5;
  static const stickSlowest = 0.5, stickFastest = 3.0;

  static double _read(String key, double usual, double low, double high) {
    final v = double.tryParse(bind.mainGetLocalOption(key: key));
    return v == null || !v.isFinite ? usual : v.clamp(low, high);
  }

  static double get speed => _read(_kSpeedOption, usual, slowest, fastest);
  static set speed(double v) =>
      bind.mainSetLocalOption(key: _kSpeedOption, value: v.toStringAsFixed(2));

  /// Quick slides go further.
  static bool get boost => bind.mainGetLocalOption(key: _kSteadyOption) != 'Y';
  static set boost(bool v) =>
      bind.mainSetLocalOption(key: _kSteadyOption, value: v ? '' : 'Y');

  /// Of the stick that moves the zoomed-in view.
  static double get stick =>
      _read(_kStickOption, 1, stickSlowest, stickFastest);
  static set stick(double v) =>
      bind.mainSetLocalOption(key: _kStickOption, value: v.toStringAsFixed(2));

  /// Phone pixels a second: up to the first a slide is slow, from the second it is quick.
  static const _slow = 80.0, _quick = 1100.0;

  double _speed = usual;
  bool _boost = true;
  Duration? _last;
  double _velocity = 0;

  /// A finger starts sliding.
  void start() {
    _speed = speed;
    _boost = boost;
    _last = null;
    _velocity = 0;
  }

  /// How far the pointer goes for the finger's `by`, felt at `at`.
  Offset apply(Offset by, Duration? at) {
    if (!_boost) return by * _speed;
    final last = _last;
    if (at != null) _last = at;
    if (at != null && last != null && at > last) {
      final s = math.max(0.004, (at - last).inMicroseconds / 1e6);
      // Evened out over some 30 ms: a single touch report is jumpy.
      _velocity += (by.distance / s - _velocity) * (1 - math.exp(-s / 0.03));
    }
    final t = ((_velocity - _slow) / (_quick - _slow)).clamp(0.0, 1.0);
    return by * (_speed * (0.7 + 1.5 * t));
  }
}

/// The speeds, in a small see-through card beside the panel. Each works at once.
Future<void> showPointerChoices(BuildContext context, double left) =>
    showDialog(
      context: context,
      barrierColor: Colors.transparent,
      builder: (_) => Align(
        alignment: Alignment.centerLeft,
        child: Padding(
          padding: EdgeInsets.fromLTRB(left, 8, 8, 8),
          child: const PointerChoices(),
        ),
      ),
    );

class PointerChoices extends StatefulWidget {
  const PointerChoices({Key? key}) : super(key: key);

  @override
  State<PointerChoices> createState() => _PointerChoicesState();
}

class _PointerChoicesState extends State<PointerChoices> {
  double _speed = PointerSpeed.speed, _stick = PointerSpeed.stick;
  bool _boost = PointerSpeed.boost;

  static const _small = TextStyle(fontSize: 11, color: Colors.white70);

  Widget _slider(String title, double v, double low, double high,
          ValueChanged<double> onChanged, ValueChanged<double> onEnd) =>
      Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('$title: ${v.toStringAsFixed(1)}×',
            textScaler: TextScaler.noScaling,
            style: const TextStyle(fontSize: 13, color: Colors.white)),
        SizedBox(
          height: 40,
          child: Row(children: [
            const Text('Slow', textScaler: TextScaler.noScaling, style: _small),
            Expanded(
              child: SliderTheme(
                data: const SliderThemeData(
                  trackHeight: 3,
                  activeTrackColor: Colors.lightGreenAccent,
                  inactiveTrackColor: Colors.white24,
                  thumbColor: Colors.white,
                  activeTickMarkColor: Colors.transparent,
                  inactiveTickMarkColor: Colors.transparent,
                  overlayShape: RoundSliderOverlayShape(overlayRadius: 16),
                ),
                child: Slider(
                  min: low,
                  max: high,
                  divisions: ((high - low) * 10).round(),
                  value: v,
                  semanticFormatterCallback: (x) =>
                      '${x.toStringAsFixed(1)} times',
                  onChanged: onChanged,
                  onChangeEnd: onEnd,
                ),
              ),
            ),
            const Text('Fast', textScaler: TextScaler.noScaling, style: _small),
          ]),
        ),
      ]);

  @override
  Widget build(BuildContext context) => Container(
        width: 320,
        decoration: BoxDecoration(
          color: Colors.black.withOpacity(0.72),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: Colors.white24),
        ),
        clipBehavior: Clip.antiAlias,
        child: Material(
          type: MaterialType.transparency,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _slider(
                    'Mouse speed',
                    _speed,
                    PointerSpeed.slowest,
                    PointerSpeed.fastest,
                    (v) => setState(() => _speed = v),
                    (v) => PointerSpeed.speed = v),
                Row(children: [
                  const Expanded(
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Further when you slide quickly',
                              textScaler: TextScaler.noScaling,
                              style:
                                  TextStyle(fontSize: 13, color: Colors.white)),
                          Text('Slow slides stay precise',
                              textScaler: TextScaler.noScaling, style: _small),
                        ]),
                  ),
                  Semantics(
                    label: 'Further when you slide quickly',
                    child: Switch(
                      value: _boost,
                      activeColor: Colors.lightGreenAccent,
                      onChanged: (v) {
                        setState(() => _boost = v);
                        PointerSpeed.boost = v;
                      },
                    ),
                  ),
                ]),
                const Text(
                    'For Pointer mode. In Touch mode it follows your finger.',
                    textScaler: TextScaler.noScaling,
                    style: _small),
                const Divider(color: Colors.white24, height: 20),
                _slider(
                    'Stick speed',
                    _stick,
                    PointerSpeed.stickSlowest,
                    PointerSpeed.stickFastest,
                    (v) => setState(() => _stick = v),
                    (v) => PointerSpeed.stick = v),
              ],
            ),
          ),
        ),
      );
}
