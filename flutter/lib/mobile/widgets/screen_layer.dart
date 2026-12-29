import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/mobile/widgets/desktop_buttons.dart';
import 'package:flutter_hbb/mobile/widgets/dictation.dart';
import 'package:flutter_hbb/mobile/widgets/edge_scroll_strip.dart';
import 'package:flutter_hbb/mobile/widgets/erase_button.dart';
import 'package:flutter_hbb/mobile/widgets/flow_field.dart';
import 'package:flutter_hbb/mobile/widgets/move_stick.dart';
import 'package:flutter_hbb/mobile/widgets/panel_actions.dart';
import 'package:flutter_hbb/mobile/widgets/read_button.dart';
import 'package:flutter_hbb/mobile/widgets/screen_items.dart';
import 'package:flutter_hbb/mobile/widgets/side_panel.dart';
import 'package:flutter_hbb/models/platform_model.dart';

const _blue = Color(0xFF378ADD);

class _Thing {
  final String label;
  final Size size;
  final Widget child;
  const _Thing(this.label, this.size, this.child);
}

/// Everything that floats over the Mac's picture: the scroll bar, the stick, the round
/// buttons and whatever the user put there from the panel, each where, as big and as
/// see-through as they want it. While they arrange it, it covers the screen.
class ScreenLayer extends StatelessWidget {
  final PanelActions actions;
  final void Function(String text) onDictated;
  final VoidCallback onEnter;

  /// A real mouse is there: no scroll bar and stick.
  final bool mouse;

  /// Whether the microphone can be used at all.
  final bool mic;

  /// Whether the panel can be opened now.
  final bool panel;

  /// How much of the bottom a keyboard covers.
  final double covered;

  const ScreenLayer({
    Key? key,
    required this.actions,
    required this.onDictated,
    required this.onEnter,
    this.mouse = false,
    this.mic = true,
    this.panel = true,
    this.covered = 0,
  }) : super(key: key);

  static const names = {'scroll': 'Scroll bar', 'stick': 'Move stick'};

  static const _panelArrow = Size(40, 120);

  Map<String, _Thing> _things(ScreenItems items) {
    final ffi = actions.ffi;
    final typing = actions.canType, mac = typing && actions.isMac;
    final editing = items.editing.value;
    final size = items.look('scroll')?.size ?? 1;
    const reading = Size.square(ReadButton.size);
    return {
      if (!mouse)
        'scroll': _Thing(
            names['scroll']!,
            const Size(ScrollPad.width, ScrollPad.height),
            ScrollPad(ffi: ffi, zoom: size)),
      if (!mouse)
        'stick': _Thing(names['stick']!, const Size.square(MoveStick.size),
            MoveStick(ffi: ffi, always: editing)),
      if (editing || (panel && !actions.open.value))
        'panel': _Thing('Panel arrow', _panelArrow,
            PanelArrow(onOpen: () => actions.setOpen(true))),
      if (mac)
        'read': _Thing('Read aloud', reading,
            ReadButton(play: true, onKey: actions.earshot)),
      if (mac)
        'stop': _Thing('Stop reading', reading,
            ReadButton(play: false, onKey: actions.earshot)),
      if (!mouse)
        for (final right in [false, true])
          right ? 'right' : 'left': _Thing(
              right ? 'Desktop to the right' : 'Desktop to the left',
              const Size(DesktopButton.width, DesktopButton.height),
              DesktopButton(ffi: ffi, right: right)),
      if (typing && mic)
        'mic': _Thing('Microphone', const Size.square(MicButton.size),
            MicButton(onText: onDictated)),
      if (typing && mic && FlowField.shared.available)
        'flow': const _Thing(
            'Wispr Flow', Size.square(MicButton.size), FlowButton()),
      if (typing && mic)
        'enter': _Thing('Enter', const Size.square(MicButton.size),
            EnterButton(onEnter: onEnter)),
      if (mac)
        'erase': _Thing('Erase', const Size.square(MicButton.size),
            EraseButton(onErase: actions.erase)),
    };
  }

  /// The usual place of what was there from the start.
  static Offset home(String id, Size box, bool upright) {
    // Where the scroll bar and the stick were put before there was all this.
    Offset? before(String option) {
      final v = bind
          .mainGetLocalOption(key: upright ? '$option-upright' : option)
          .split(',')
          .map(double.tryParse)
          .toList();
      return v.length == 2 && v[0] != null && v[1] != null
          ? Offset(v[0]!, v[1]!)
          : null;
    }

    const row = 32.0; // the middle of the bottom row, from below
    const side = ScrollPad.edge + MicButton.size / 2;
    final w = box.width, h = box.height;
    switch (id) {
      case 'scroll':
        final at =
            before('phone-scroll-pad-at') ?? Offset(1, upright ? 1 : 0.5);
        const wide = ScrollPad.width, high = ScrollPad.height;
        return Offset(at.dx * (w - wide - ScrollPad.margin) + wide / 2,
            at.dy * math.max(0, h - MicButton.size - 8 - high) + high / 2);
      case 'stick':
        const s = MoveStick.size;
        final at = before('phone-stick-place');
        return at == null
            // Left of Wispr Flow.
            ? Offset(w - side - 60 - 34 - s / 2, h - 66 - s / 2)
            : Offset(at.dx * (w - s) + s / 2, at.dy * (h - s) + s / 2);
      case 'panel':
        return Offset(_panelArrow.width / 2, h / 2);
      case 'read' || 'stop':
        return Offset(4 + ReadButton.size / 2,
            h / 2 + _panelArrow.height / 2 + 21 + (id == 'stop' ? 50 : 0));
      case 'enter':
        return Offset(w - side, h - row);
      case 'erase':
        // Over Enter; upright the scroll bar is there.
        return upright
            ? Offset(w - side - 60 - 188, h - row)
            : Offset(w - side, h - row - 60);
      case 'flow':
        return Offset(w - side - 60, h - row - 60);
      case 'mic':
        return Offset(w - side - 60, h - row);
      case 'right':
        return Offset(w - side - 60 - 62, h - row);
      case 'left':
        return Offset(w - side - 60 - 126, h - row);
    }
    return Offset(w / 2, h / 2);
  }

  @override
  Widget build(BuildContext context) {
    final items = ScreenItems.shared;
    return LayoutBuilder(builder: (context, constraints) {
      final box = constraints.biggest;
      final upright =
          MediaQuery.of(context).orientation == Orientation.portrait;
      items.hold(upright: upright);
      return AnimatedBuilder(
        animation: Listenable.merge([items, actions.changes]),
        builder: (context, _) {
          items.box = box;
          final editing = items.editing.value;
          final things = _things(items);
          final sections = actions.sections();
          for (final (_, buttons) in sections) {
            for (final a in buttons) {
              // Those are left out above for a reason.
              if (ScreenItems.own.contains(a.id)) continue;
              things.putIfAbsent(
                  a.id,
                  () => _Thing(a.label, PanelButton.size,
                      PanelButton(a, onScreen: true)));
            }
          }
          final inset =
              !editing && panel && actions.open.value ? SidePanel.width : 0.0;
          items.rects.clear();
          final placed = <(String, _Thing, ItemLook, Rect)>[];
          for (final id in items.shown) {
            final thing = things[id];
            if (thing == null) continue;
            final look = items.look(id)!;
            final size = thing.size * look.size;
            final at = look.at;
            var middle = items.inside(
                at == null
                    ? home(id, box, upright)
                    : Offset(at.dx * box.width, at.dy * box.height),
                size);
            var r = Rect.fromCenter(
                center: middle, width: size.width, height: size.height);
            final tool = id == 'stick' || id == 'scroll';
            if (r.left < inset) {
              // The open panel has the buttons too.
              if (!tool) continue;
              r = r.translate(inset - r.left, 0);
            }
            if (!editing && covered > 0 && r.bottom > box.height - covered) {
              if (!tool) continue;
              r = r.translate(
                  0, math.max(-r.top, box.height - covered - r.bottom));
            }
            items.rects[id] = r;
            placed.add((id, thing, look, r));
          }
          final all = [
            for (final (id, thing, look, r) in placed)
              Positioned.fromRect(
                key: ValueKey(id),
                rect: r,
                child: Opacity(
                  opacity: look.opacity,
                  child: FittedBox(
                    child: SizedBox.fromSize(
                        size: thing.size,
                        child: IgnorePointer(
                            ignoring: editing, child: thing.child)),
                  ),
                ),
              ),
          ];
          return Stack(children: [
            if (editing)
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => items.select(null),
                  onScaleStart: (_) {},
                  child: ColoredBox(color: Colors.black.withOpacity(0.35)),
                ),
              ),
            ...all,
            if (editing)
              Positioned.fill(
                  child: _Editor(
                placed: [for (final (id, t, _, r) in placed) (id, t.label, r)],
                sections: sections,
                things: things,
              )),
          ]);
        },
      );
    });
  }
}

/// Frames to grab each thing by, and the card with its settings.
class _Editor extends StatefulWidget {
  final List<(String, String, Rect)> placed;
  final List<(String, List<PanelAction>)> sections;
  final Map<String, _Thing> things;
  const _Editor(
      {Key? key,
      required this.placed,
      required this.sections,
      required this.things})
      : super(key: key);

  @override
  State<_Editor> createState() => _EditorState();
}

class _EditorState extends State<_Editor> {
  final items = ScreenItems.shared;
  bool _adding = false;
  Offset _start = Offset.zero;
  double _startSize = 1;

  /// Dragging the corner.
  bool _sizing = false;

  /// Where the card is, kept while things move so that it doesn't jump about.
  bool _below = false;

  static const _cardWidth = 316.0;

  void _choose(String id) {
    if (items.selected == id) return;
    HapticFeedback.selectionClick();
    items.select(id);
  }

  Widget _frame(String id, String label, Rect r) {
    final on = items.selected == id;
    // Small things still get a finger's worth.
    final touch = Rect.fromCenter(
        center: r.center,
        width: math.max(r.width, 40),
        height: math.max(r.height, 40));
    return Positioned.fromRect(
      key: ValueKey('frame-$id'),
      rect: touch,
      child: Semantics(
        label: label,
        selected: on,
        button: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          dragStartBehavior: DragStartBehavior.down,
          onTap: () => _choose(id),
          onPanStart: (d) {
            _choose(id);
            _start = d.globalPosition;
            items.grab(id);
          },
          onPanUpdate: (d) => items.drag(d.globalPosition - _start),
          onPanEnd: (_) => items.drop(),
          onPanCancel: items.drop,
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                  color: on ? _blue : Colors.white54, width: on ? 2 : 1),
            ),
          ),
        ),
      ),
    );
  }

  Widget _corner(String id, Rect r) {
    const s = 36.0;
    final at = Offset((r.right + 2).clamp(s / 2, items.box.width - s / 2),
        (r.bottom + 2).clamp(s / 2, items.box.height - s / 2));
    return Positioned.fromRect(
      key: const Key('edit-corner'),
      rect: Rect.fromCenter(center: at, width: s, height: s),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        dragStartBehavior: DragStartBehavior.down,
        onPanStart: (d) {
          items.mark();
          _start = d.globalPosition;
          _startSize = items.look(id)!.size;
          setState(() => _sizing = true);
        },
        onPanUpdate: (d) {
          final by = d.globalPosition - _start;
          final natural = widget.things[id]!.size;
          final grown = (by.dx + by.dy) / (natural.width + natural.height) * 2;
          items.set(id, items.look(id)!.copyWith(size: _startSize + grown));
        },
        onPanEnd: (_) => _sized(id),
        onPanCancel: () => _sized(id),
        child: Center(
          child: Container(
            width: 20,
            height: 20,
            decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: _blue,
                border: Border.all(color: Colors.white, width: 1.5)),
            child:
                const Icon(Icons.open_in_full, size: 11, color: Colors.white),
          ),
        ),
      ),
    );
  }

  void _sized(String id) {
    if (!_sizing) return;
    setState(() => _sizing = false);
    items.set(id, items.look(id)!, save: true);
  }

  static const _white = TextStyle(fontSize: 13, color: Colors.white);

  Widget _slider(String title, String shown, double v, double low, double high,
          ValueChanged<double> set, VoidCallback end) =>
      SizedBox(
        height: 38,
        child: Row(children: [
          SizedBox(
              width: 92,
              child:
                  Text(title, textScaler: TextScaler.noScaling, style: _white)),
          Expanded(
            child: SliderTheme(
              data: const SliderThemeData(
                trackHeight: 3,
                activeTrackColor: _blue,
                inactiveTrackColor: Colors.white24,
                thumbColor: Colors.white,
                overlayShape: RoundSliderOverlayShape(overlayRadius: 14),
              ),
              child: Slider(
                  min: low,
                  max: high,
                  value: v.clamp(low, high),
                  onChangeStart: (_) => items.mark(),
                  onChanged: set,
                  onChangeEnd: (_) => end()),
            ),
          ),
          SizedBox(
              width: 40,
              child: Text(shown,
                  textAlign: TextAlign.right,
                  textScaler: TextScaler.noScaling,
                  style: const TextStyle(fontSize: 12, color: Colors.white70))),
        ]),
      );

  Widget _button(String label, IconData icon, VoidCallback? onTap,
          {bool filled = false}) =>
      Material(
        color: filled ? _blue : Colors.white.withOpacity(0.1),
        borderRadius: BorderRadius.circular(10),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(icon,
                  size: 16,
                  color: onTap == null ? Colors.white30 : Colors.white),
              const SizedBox(width: 6),
              Text(label,
                  textScaler: TextScaler.noScaling,
                  style: TextStyle(
                      fontSize: 12.5,
                      color: onTap == null ? Colors.white30 : Colors.white)),
            ]),
          ),
        ),
      );

  Widget _undo() => IconButton(
      tooltip: 'Undo',
      visualDensity: VisualDensity.compact,
      icon: Icon(Icons.undo,
          size: 20, color: items.canUndo ? Colors.white : Colors.white30),
      onPressed: items.canUndo ? items.undo : null);

  List<Widget> _settings() {
    final id = items.selected;
    final thing = id == null ? null : widget.things[id];
    final look = id == null ? null : items.look(id);
    return [
      Row(children: [
        Expanded(
          child: Text(
              thing == null
                  ? 'Drag to move.\nTap one to change it.'
                  : thing.label,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textScaler: TextScaler.noScaling,
              style: thing == null
                  ? _white
                  : const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: Colors.white)),
        ),
        _undo(),
        const SizedBox(width: 4),
        _button('Done', Icons.check, items.finish, filled: true),
      ]),
      if (id != null && thing != null && look != null) ...[
        const SizedBox(height: 4),
        _slider(
            'Size',
            '${(look.size * 100).round()}%',
            look.size,
            ItemLook.smallest,
            ItemLook.biggest,
            (v) => items.set(id, look.copyWith(size: v)),
            () => items.set(id, items.look(id)!, save: true)),
        _slider(
            'See-through',
            '${((1 - look.opacity) * 100).round()}%',
            1 - look.opacity,
            0,
            1 - ItemLook.faintest,
            (v) => items.set(id, look.copyWith(opacity: 1 - v)),
            () => items.set(id, items.look(id)!, save: true)),
      ],
      const SizedBox(height: 8),
      Wrap(spacing: 8, runSpacing: 8, children: [
        _button('Add buttons', Icons.add, () => setState(() => _adding = true)),
        if (id != null && id != 'panel')
          _button('Take off', Icons.close, () => items.remove(id))
        else if (id == null)
          _button('Start over', Icons.restart_alt, items.reset),
      ]),
    ];
  }

  Widget _chip(String id, IconData icon, String label) {
    final on = items.look(id) != null;
    return Semantics(
      selected: on,
      button: true,
      child: Material(
        color: on ? _blue.withOpacity(0.45) : Colors.white.withOpacity(0.08),
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: BorderSide(color: on ? _blue : Colors.transparent)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () {
            HapticFeedback.selectionClick();
            on
                ? items.remove(id)
                : items.add(id, widget.things[id]?.size ?? PanelButton.size);
          },
          child: SizedBox(
            width: 66,
            height: 48,
            child:
                Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              Icon(icon, size: 19, color: Colors.white),
              const SizedBox(height: 2),
              Text(label,
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.clip,
                  textScaler: TextScaler.noScaling,
                  style: const TextStyle(fontSize: 10, color: Colors.white)),
            ]),
          ),
        ),
      ),
    );
  }

  List<Widget> _add() {
    final more = [
      ('scroll', Icons.unfold_more, 'Scroll bar'),
      ('stick', Icons.control_camera, 'Stick'),
      ('mic', Icons.mic, 'Mic'),
    ].where((m) => widget.things.containsKey(m.$1)).toList();
    Widget group(String title, List<Widget> chips) => Padding(
          padding: const EdgeInsets.only(top: 8),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title,
                textScaler: TextScaler.noScaling,
                style: const TextStyle(fontSize: 11, color: Colors.white60)),
            const SizedBox(height: 4),
            Wrap(spacing: 6, runSpacing: 6, children: chips),
          ]),
        );
    return [
      Row(children: [
        IconButton(
            tooltip: 'Back',
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.arrow_back, size: 20, color: Colors.white),
            onPressed: () => setState(() => _adding = false)),
        const Expanded(
            child: Text('Tap to add or take off',
                textScaler: TextScaler.noScaling, style: _white)),
        _undo(),
      ]),
      Flexible(
        child: SingleChildScrollView(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (more.isNotEmpty)
              group('Tools', [
                for (final (id, icon, label) in more) _chip(id, icon, label)
              ]),
            for (final (title, buttons) in widget.sections)
              if (buttons.isNotEmpty)
                group(title,
                    [for (final a in buttons) _chip(a.id, a.icon, a.label)]),
          ]),
        ),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final box = items.box;
    final id = items.selected;
    final rect = id == null ? null : items.rects[id];
    // Without its corner, nothing would tell that the finger left it.
    if (id == null) _below = _sizing = false;
    final busy = items.moving || _sizing;
    if (!busy && !_adding && rect != null) {
      final across = Rect.fromLTRB(box.width / 2 - _cardWidth / 2 - 8, 0,
          box.width / 2 + _cardWidth / 2 + 8, box.height);
      if (rect.overlaps(across)) _below = rect.center.dy < box.height / 2;
    }
    final width = math.min(_cardWidth, box.width - 16);
    return Stack(children: [
      for (final (id, label, r) in widget.placed) _frame(id, label, r),
      if (items.lineX != null)
        Positioned(
            left: items.lineX! - 0.5,
            top: 0,
            bottom: 0,
            width: 1,
            child: const IgnorePointer(child: ColoredBox(color: _blue))),
      if (items.lineY != null)
        Positioned(
            top: items.lineY! - 0.5,
            left: 0,
            right: 0,
            height: 1,
            child: const IgnorePointer(child: ColoredBox(color: _blue))),
      if (id != null && rect != null && !_adding && !items.moving)
        _corner(id, rect),
      // Out of the way while something is being dragged.
      Positioned(
        left: (box.width - width) / 2,
        width: width,
        top: 8,
        bottom: 8,
        child: Align(
          alignment: _below ? Alignment.bottomCenter : Alignment.topCenter,
          child: IgnorePointer(
            ignoring: busy,
            child: AnimatedOpacity(
              duration: const Duration(milliseconds: 120),
              opacity: busy ? 0 : 1,
              child: Material(
                color: const Color(0xFF1F2024),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                    side: const BorderSide(color: Colors.white24)),
                clipBehavior: Clip.antiAlias,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 10, 10, 12),
                  child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: _adding ? _add() : _settings()),
                ),
              ),
            ),
          ),
        ),
      ),
    ]);
  }
}

/// Opens the side panel.
class PanelArrow extends StatelessWidget {
  final VoidCallback onOpen;
  const PanelArrow({Key? key, required this.onOpen}) : super(key: key);

  @override
  Widget build(BuildContext context) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onOpen,
        onHorizontalDragEnd: (_) => onOpen(),
        child: Semantics(
          button: true,
          label: 'Open the panel',
          child: Padding(
            padding: const EdgeInsets.fromLTRB(4, 24, 12, 24),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: Colors.black.withOpacity(0.45),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: Colors.white24),
              ),
              child: const Center(
                  child:
                      Icon(Icons.chevron_right, size: 20, color: Colors.white)),
            ),
          ),
        ),
      );
}
