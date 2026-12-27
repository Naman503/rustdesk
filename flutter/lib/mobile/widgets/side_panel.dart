import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/mobile/widgets/earshot_link.dart';
import 'package:flutter_hbb/mobile/widgets/desktop_buttons.dart';
import 'package:flutter_hbb/mobile/widgets/edge_scroll_strip.dart';
import 'package:flutter_hbb/mobile/widgets/fast_lane.dart';
import 'package:flutter_hbb/mobile/widgets/mac_room.dart';
import 'package:flutter_hbb/mobile/widgets/pointer_speed.dart';
import 'package:flutter_hbb/mobile/widgets/read_button.dart';
import 'package:flutter_hbb/mobile/widgets/speed_choices.dart';
import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_hbb/models/platform_model.dart';

const _kPanelClosedOption = 'phone-side-panel-closed';

/// See-through panel on the left edge with everything the bottom bar and the Earshot bar
/// had, plus Mac desktops and shortcuts. In landscape it sits in the empty space beside
/// the Mac picture. Tap the arrow to fold it into a small handle; it stays as you left it.
class SidePanel extends StatefulWidget {
  final FFI ffi;
  final VoidCallback onDisconnect;
  final VoidCallback onKeyboard;
  final VoidCallback onDisplay;
  final VoidCallback onToggleTouchMode;
  final VoidCallback onGestures;
  final VoidCallback onChat;
  final VoidCallback onMore;

  const SidePanel({
    Key? key,
    required this.ffi,
    required this.onDisconnect,
    required this.onKeyboard,
    required this.onDisplay,
    required this.onToggleTouchMode,
    required this.onGestures,
    required this.onChat,
    required this.onMore,
  }) : super(key: key);

  /// Space the open panel takes from the left edge (logical pixels).
  static const double width = 124;

  /// And the closed one: its arrow and the reading buttons.
  static const double closedWidth = 56;

  @override
  State<SidePanel> createState() => _SidePanelState();
}

class _SidePanelState extends State<SidePanel> {
  bool _open = bind.mainGetLocalOption(key: _kPanelClosedOption) != 'Y';

  FFI get ffi => widget.ffi;

  @override
  void initState() {
    super.initState();
    _cover(_open ? SidePanel.width : 0);
  }

  /// It also comes and goes with the keyboard, in the middle of a build.
  void _cover(double width) {
    final canvas = ffi.canvasModel;
    WidgetsBinding.instance
        .addPostFrameCallback((_) => canvas.setMobileLeftInset(width));
  }

  @override
  void dispose() {
    _cover(0);
    super.dispose();
  }

  void _setOpen(bool v) {
    setState(() => _open = v);
    ffi.canvasModel.setMobileLeftInset(v ? SidePanel.width : 0);
    bind.mainSetLocalOption(key: _kPanelClosedOption, value: v ? '' : 'Y');
  }

  void _key(String name,
      {bool cmd = false, bool ctrl = false, bool alt = false}) {
    if (!ffi.ffiModel.keyboard) return;
    bind.sessionInputKey(
        sessionId: ffi.sessionId,
        name: name,
        down: false,
        press: true,
        alt: alt,
        ctrl: ctrl,
        shift: false,
        command: cmd);
  }

  void _earshot(String name) => _key(name, ctrl: true, alt: true);

  Widget _btn(IconData icon, String label, VoidCallback? onTap,
      {Color color = Colors.white}) {
    final c = onTap == null ? Colors.white38 : color;
    return SizedBox(
      width: 54,
      height: 46,
      child: Material(
        color: Colors.white.withOpacity(0.07),
        borderRadius: BorderRadius.circular(10),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Semantics(
            button: true,
            label: label,
            excludeSemantics: true,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, size: 20, color: c),
                const SizedBox(height: 2),
                Text(label,
                    maxLines: 1,
                    overflow: TextOverflow.clip,
                    softWrap: false,
                    textScaler: TextScaler.noScaling,
                    style: TextStyle(fontSize: 9.5, color: c)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _desktop(IconData icon, String label, {required bool right}) =>
      AnimatedBuilder(
        animation: MacDesktops.shared,
        builder: (context, _) {
          final d = MacDesktops.shared;
          return _btn(
              icon,
              label,
              (right ? d.hasRight : d.hasLeft)
                  ? () => d.go(widget.ffi, right: right)
                  : null);
        },
      );

  Widget _section(String title, List<Widget> buttons) => Padding(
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
            Wrap(spacing: 4, runSpacing: 4, children: buttons),
          ],
        ),
      );

  /// Where Earshot is heard: this phone (Mac silent) or the Mac. Dim while Earshot
  /// isn't linked (its voice then comes with RustDesk's own sound).
  Widget _audioFrom() => AnimatedBuilder(
        animation: EarshotLink.shared,
        builder: (context, _) {
          final link = EarshotLink.shared;
          final onPhone = link.audioFrom == 'phone';
          return _btn(
            onPhone ? Icons.phone_android : Icons.laptop_mac,
            onPhone ? 'On phone' : 'On Mac',
            link.connected
                ? () {
                    link.setAudioFrom(onPhone ? 'mac' : 'phone');
                    showToast(onPhone
                        ? 'Sound plays on the Mac'
                        : 'Sound plays on this phone, the Mac is silent');
                  }
                : null,
            color: onPhone ? Colors.lightGreenAccent : Colors.white,
          );
        },
      );

  /// Lit when on. Fast lane: taps and keys don't wait behind the picture.
  /// Fast mode: how small and soft a picture, and desktops fade instead of slide.
  Widget _speed() => AnimatedBuilder(
        animation: FastLane.shared,
        builder: (context, _) {
          final lane = FastLane.shared;
          const lit = Colors.lightGreenAccent;
          return _section('Speed', [
            _btn(
              Icons.bolt,
              lane.askingCode ?? 'Fast lane',
              switch (lane.control) {
                'ask' => lane.ask,
                'on' => () {
                    lane.setWanted(!lane.wanted);
                    showToast(lane.wanted
                        ? 'Taps and keys no longer wait for the picture'
                        : 'Taps and keys go the usual way');
                  },
                _ => null,
              },
              color: lane.on ? lit : Colors.white,
            ),
            _btn(
              Icons.speed,
              'Fast mode',
              () => showSpeedChoices(context, ffi, SidePanel.width),
              color: lane.fastMode ||
                      (lane.picture ?? Picture.sharp) != Picture.sharp
                  ? lit
                  : Colors.white,
            ),
          ]);
        },
      );

  /// Lit: two fingers zoom and scroll in the Mac's apps, as on its trackpad.
  Widget _trackpad() => AnimatedBuilder(
        animation: FastLane.shared,
        builder: (context, _) {
          final lane = FastLane.shared;
          return _btn(
            Icons.pinch,
            'Trackpad',
            switch (lane.control) {
              'ask' => lane.ask,
              'on' => () {
                  lane.setTrackpad(!lane.trackpadOn);
                  showToast(lane.trackpad
                      ? 'Two fingers zoom and scroll in the Mac\'s app'
                      : 'Two fingers zoom and move your own view');
                },
              _ => null,
            },
            color: lane.trackpadOn ? Colors.lightGreenAccent : Colors.white,
          );
        },
      );

  /// The Mac's camera and microphone. Lit when on.
  Widget _room() => AnimatedBuilder(
        animation: Listenable.merge([MacRoom.shared, FastLane.shared]),
        builder: (context, _) {
          final r = MacRoom.shared;
          final can = FastLane.shared.control != 'off';
          const lit = Colors.lightGreenAccent;
          return _section('At the Mac', [
            _btn(Icons.videocam, 'Camera',
                can || r.camera ? r.toggleCamera : null,
                color: r.camera ? lit : Colors.white),
            _btn(Icons.hearing, 'Listen', can || r.mic ? r.toggleMic : null,
                color: r.mic ? lit : Colors.white),
          ]);
        },
      );

  bool get _macControls =>
      ffi.ffiModel.keyboard &&
      !ffi.ffiModel.viewOnly &&
      ffi.ffiModel.pi.platform == kPeerPlatformMacOS;

  Widget _handle() => Align(
        alignment: Alignment.centerLeft,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Keeps the arrow in the middle.
            if (_macControls) const SizedBox(height: ReadButtons.height),
            _arrow(),
            if (_macControls)
              Padding(
                padding: const EdgeInsets.only(left: 4),
                child: ReadButtons(onKey: _earshot),
              ),
          ],
        ),
      );

  Widget _arrow() => GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => _setOpen(true),
          onHorizontalDragEnd: (_) => _setOpen(true),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(4, 24, 12, 24),
            child: Container(
              width: 24,
              height: 72,
              decoration: BoxDecoration(
                color: Colors.black.withOpacity(0.45),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: Colors.white24),
              ),
              child: const Icon(Icons.chevron_right,
                  size: 20, color: Colors.white),
            ),
          ),
        );

  @override
  Widget build(BuildContext context) {
    if (!_open) return _handle();
    final canType = ffi.ffiModel.keyboard && !ffi.ffiModel.viewOnly;
    final isMac = ffi.ffiModel.pi.platform == kPeerPlatformMacOS;
    final touch = ffi.ffiModel.touchMode;
    // Settings an administrator can hide, as in the bar this panel replaced.
    bool shown(String key) => bind.mainGetBuildinOption(key: key) != 'Y';
    final showDisplay = shown(kOptionHideToolbarDisplaySettings);
    final showInput = canType && shown(kOptionHideToolbarKeyboardSettings);
    return Align(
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
              Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                IconButton(
                    tooltip: 'Hide panel',
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.chevron_left, color: Colors.white),
                    onPressed: () => _setOpen(false)),
                IconButton(
                    tooltip: 'Disconnect',
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.power_settings_new,
                        color: Colors.redAccent, size: 20),
                    onPressed: widget.onDisconnect),
              ]),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(2, 0, 2, 4),
                  child: Column(children: [
                    _section('Control', [
                      if (canType)
                        _btn(Icons.keyboard, 'Keyboard', widget.onKeyboard),
                      if (showInput)
                        _btn(touch ? Icons.touch_app : Icons.mouse,
                            touch ? 'Touch' : 'Pointer', () {
                          widget.onToggleTouchMode();
                          setState(() {});
                          showToast(ffi.ffiModel.touchMode
                              ? 'Touch: tap where you want to click'
                              : 'Pointer: slide to move the pointer, tap to click');
                        }),
                      if (canType && isMac) _trackpad(),
                      if (showInput)
                        _btn(Icons.ads_click, 'Mouse',
                            () => showPointerChoices(context, SidePanel.width)),
                    ]),
                    if (canType && isMac) _speed(),
                    if (canType && isMac) _room(),
                    if (canType && isMac)
                      _section('Read aloud', [
                        _audioFrom(),
                        _btn(Icons.play_arrow, 'Read', () => _earshot('VK_R')),
                        _btn(Icons.pause, 'Pause', () => _earshot('VK_P')),
                        _btn(Icons.stop, 'Stop', () => _earshot('VK_S')),
                      ]),
                    if (canType && isMac)
                      _section('Desktops', [
                        _desktop(Icons.arrow_back, 'Left', right: false),
                        _desktop(Icons.arrow_forward, 'Right', right: true),
                        _btn(Icons.grid_view, 'All',
                            () => sendDesktopGestureKey(ffi, 'VK_UP')),
                        _btn(Icons.filter_none, 'App',
                            () => sendDesktopGestureKey(ffi, 'VK_DOWN')),
                      ]),
                    if (canType && isMac)
                      _section('Shortcuts', [
                        _btn(Icons.copy, 'Copy', () => _key('VK_C', cmd: true)),
                        _btn(Icons.paste, 'Paste',
                            () => _key('VK_V', cmd: true)),
                        _btn(Icons.undo, 'Undo', () => _key('VK_Z', cmd: true)),
                        _btn(Icons.select_all, 'All text',
                            () => _key('VK_A', cmd: true)),
                        _btn(Icons.search, 'Spotlight',
                            () => _key('VK_SPACE', cmd: true)),
                        _btn(Icons.swap_horiz, 'Last app',
                            () => _key('VK_TAB', cmd: true)),
                        _btn(Icons.keyboard_return, 'Enter',
                            () => _key('VK_ENTER')),
                        _btn(Icons.cancel_outlined, 'Esc',
                            () => _key('VK_ESCAPE')),
                      ]),
                    _section('Session', [
                      if (showDisplay)
                        _btn(Icons.tv, 'Display', widget.onDisplay),
                      if (showInput)
                        _btn(Icons.help_outline, 'Gestures', widget.onGestures),
                      _btn(Icons.chat_bubble_outline, 'Chat', widget.onChat),
                      _btn(Icons.more_horiz, 'More', widget.onMore),
                    ]),
                  ]),
                ),
              ),
            ])),
      ),
    );
  }
}
