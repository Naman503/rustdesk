import 'package:flutter/material.dart';
import 'package:flutter_hbb/mobile/widgets/panel_actions.dart';

/// See-through panel on the left edge with everything the bottom bar and the Earshot bar
/// had, plus Mac desktops and shortcuts. In landscape it sits in the empty space beside
/// the Mac picture. Closed, it is only an arrow on the screen; it stays as you left it.
class SidePanel extends StatefulWidget {
  final PanelActions actions;
  const SidePanel({Key? key, required this.actions}) : super(key: key);

  /// Space the open panel takes from the left edge (logical pixels).
  static const double width = 124;

  @override
  State<SidePanel> createState() => _SidePanelState();
}

class _SidePanelState extends State<SidePanel> {
  PanelActions get actions => widget.actions;

  @override
  void initState() {
    super.initState();
    actions.open.addListener(_openChanged);
    _cover(actions.open.value ? SidePanel.width : 0);
  }

  void _openChanged() => actions.ffi.canvasModel
      .setMobileLeftInset(actions.open.value ? SidePanel.width : 0);

  /// It also comes and goes with the keyboard, in the middle of a build.
  void _cover(double width) {
    final canvas = actions.ffi.canvasModel;
    WidgetsBinding.instance
        .addPostFrameCallback((_) => canvas.setMobileLeftInset(width));
  }

  @override
  void dispose() {
    actions.open.removeListener(_openChanged);
    _cover(0);
    super.dispose();
  }

  Widget _section(String title, List<PanelAction> buttons) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(left: 2, bottom: 3),
              child: Text(title,
                  textScaler: TextScaler.noScaling,
                  style: const TextStyle(fontSize: 10, color: Colors.white60)),
            ),
            Wrap(
                spacing: 4,
                runSpacing: 4,
                children: [for (final a in buttons) PanelButton(a)]),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
      animation: actions.changes,
      builder: (context, _) =>
          actions.open.value ? _panel() : const SizedBox.shrink());

  Widget _panel() => Align(
        alignment: Alignment.centerLeft,
        child: Container(
          width: SidePanel.width - 6,
          margin: const EdgeInsets.fromLTRB(3, 4, 3, 4),
          decoration: BoxDecoration(
            color: Colors.black.withOpacity(0.45),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: Colors.white12),
          ),
          clipBehavior: Clip.antiAlias,
          child: Material(
              type: MaterialType.transparency,
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      IconButton(
                          tooltip: 'Hide panel',
                          visualDensity: VisualDensity.compact,
                          icon: const Icon(Icons.chevron_left,
                              color: Colors.white),
                          onPressed: () => actions.setOpen(false)),
                      IconButton(
                          tooltip: 'Disconnect',
                          visualDensity: VisualDensity.compact,
                          icon: const Icon(Icons.power_settings_new,
                              color: Colors.redAccent, size: 20),
                          onPressed: actions.onDisconnect),
                    ]),
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(2, 0, 2, 4),
                    child: Column(children: [
                      for (final (title, buttons) in actions.sections())
                        _section(title, buttons),
                    ]),
                  ),
                ),
              ])),
        ),
      );
}
