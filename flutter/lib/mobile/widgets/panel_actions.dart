import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/mobile/widgets/desktop_buttons.dart';
import 'package:flutter_hbb/mobile/widgets/earshot_link.dart';
import 'package:flutter_hbb/mobile/widgets/edge_scroll_strip.dart';
import 'package:flutter_hbb/mobile/widgets/fast_lane.dart';
import 'package:flutter_hbb/mobile/widgets/flow_field.dart';
import 'package:flutter_hbb/mobile/widgets/mac_room.dart';
import 'package:flutter_hbb/mobile/widgets/pointer_speed.dart';
import 'package:flutter_hbb/mobile/widgets/screen_items.dart';
import 'package:flutter_hbb/mobile/widgets/speed_choices.dart';
import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_hbb/models/platform_model.dart';

const _kPanelClosedOption = 'phone-side-panel-closed';
const _lit = Colors.lightGreenAccent;

/// One button: in the side panel, and on the screen if put there.
class PanelAction {
  /// Kept with the screen's layout: never change one.
  final String id;
  final IconData icon;
  final String label;
  final Color color;

  /// Null: not possible right now.
  final void Function(BuildContext context)? onTap;
  const PanelAction(this.id, this.icon, this.label, this.onTap,
      {this.color = Colors.white});
}

/// Everything the side panel can do, as it is at this moment.
class PanelActions {
  final FFI ffi;
  final VoidCallback onDisconnect;
  final VoidCallback onKeyboard;
  final VoidCallback onDisplay;
  final VoidCallback onToggleTouchMode;
  final VoidCallback onGestures;
  final VoidCallback onChat;
  final VoidCallback onMore;

  /// The Mac's own screens are black and its keyboard and mouse blocked, so nobody there
  /// sees the work. Call [privacyChanged] when it changes.
  final bool Function()? isPrivate;

  /// Switches that; null when the Mac can't.
  final VoidCallback? Function(BuildContext context)? onPrivate;

  PanelActions({
    required this.ffi,
    required this.onDisconnect,
    required this.onKeyboard,
    required this.onDisplay,
    required this.onToggleTouchMode,
    required this.onGestures,
    required this.onChat,
    required this.onMore,
    this.isPrivate,
    this.onPrivate,
  });

  void privacyChanged() => _touch.value++;

  /// Whether the panel is open.
  late final ValueNotifier<bool> open =
      ValueNotifier(bind.mainGetLocalOption(key: _kPanelClosedOption) != 'Y');
  final _touch = ValueNotifier(0);

  /// Camera and microphone on or off. MacRoom itself tells of every camera picture.
  static final ValueNotifier<(bool, bool)> _room = () {
    final room = MacRoom.shared;
    final v = ValueNotifier((room.camera, room.mic));
    room.addListener(() => v.value = (room.camera, room.mic));
    return v;
  }();

  late final Listenable changes = Listenable.merge([
    open,
    _touch,
    MacDesktops.shared,
    EarshotLink.shared,
    FastLane.shared,
    FlowField.shared,
    _room,
  ]);

  void setOpen(bool v) {
    open.value = v;
    bind.mainSetLocalOption(key: _kPanelClosedOption, value: v ? '' : 'Y');
  }

  bool get canType => ffi.ffiModel.keyboard && !ffi.ffiModel.viewOnly;
  bool get isMac => ffi.ffiModel.pi.platform == kPeerPlatformMacOS;

  void key(String name,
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

  void erase({required bool word}) {
    if (canType) key('VK_BACK', alt: word);
  }

  void earshot(String name) => key(name, ctrl: true, alt: true);

  /// Where a card opened by a button starts: beside the open panel.
  double _left(BuildContext context) => open.value ? 124 : 8;

  /// Lit when on. Taps and keys don't wait behind the picture.
  PanelAction _lane() {
    final lane = FastLane.shared;
    return PanelAction(
      'lane',
      Icons.bolt,
      lane.askingCode ?? 'Fast lane',
      switch (lane.control) {
        'ask' => (_) => lane.ask(),
        'on' => (_) {
            lane.setWanted(!lane.wanted);
            showToast(lane.wanted
                ? 'Taps and keys no longer wait for the picture'
                : 'Taps and keys go the usual way');
          },
        _ => null,
      },
      color: lane.on ? _lit : Colors.white,
    );
  }

  /// Lit: two fingers zoom and scroll in the Mac's apps, as on its trackpad.
  PanelAction _trackpad() {
    final lane = FastLane.shared;
    return PanelAction(
      'trackpad',
      Icons.pinch,
      'Trackpad',
      switch (lane.control) {
        'ask' => (_) => lane.ask(),
        'on' => (_) {
            lane.setTrackpad(!lane.trackpadOn);
            showToast(lane.trackpad
                ? 'Two fingers zoom and scroll in the Mac\'s app'
                : 'Two fingers zoom and move your own view');
          },
        _ => null,
      },
      color: lane.trackpadOn ? _lit : Colors.white,
    );
  }

  /// Lit: Wispr Flow's own floating button can show while the keyboard is closed.
  PanelAction _flow() {
    final flow = FlowField.shared;
    return PanelAction(
      'flow',
      Icons.graphic_eq,
      'Flow',
      (_) {
        flow.setWanted(!flow.wanted);
        showToast(flow.wanted
            ? 'Wispr Flow can type without the keyboard'
            : 'Wispr Flow needs the keyboard open');
      },
      color: flow.wanted ? _lit : Colors.white,
    );
  }

  PanelAction _private() {
    final on = isPrivate?.call() ?? false;
    final exposed = on && FastLane.shared.exposed;
    return PanelAction(
      'private',
      on && !exposed ? Icons.visibility_off : Icons.visibility,
      exposed ? 'Exposed' : 'Private',
      // Whether it can is only known by asking, as in the Display menu.
      onPrivate == null ? null : (c) => _switchPrivate(c),
      color: exposed
          ? Colors.orangeAccent
          : on
              ? _lit
              : Colors.white,
    );
  }

  void _switchPrivate(BuildContext context) {
    final go = onPrivate?.call(context);
    if (go == null) {
      showToast('This Mac can\'t hide its screen');
    } else {
      go();
    }
  }

  /// Where Earshot is heard: this phone (Mac silent) or the Mac. Dim while Earshot
  /// isn't linked (its voice then comes with RustDesk's own sound).
  PanelAction _audioFrom() {
    final link = EarshotLink.shared;
    final onPhone = link.audioFrom == 'phone';
    return PanelAction(
      'sound',
      onPhone ? Icons.phone_android : Icons.laptop_mac,
      onPhone ? 'On phone' : 'On Mac',
      link.connected
          ? (_) {
              link.setAudioFrom(onPhone ? 'mac' : 'phone');
              showToast(onPhone
                  ? 'Sound plays on the Mac'
                  : 'Sound plays on this phone, the Mac is silent');
            }
          : null,
      color: onPhone ? _lit : Colors.white,
    );
  }

  List<(String, List<PanelAction>)> sections() {
    final touch = ffi.ffiModel.touchMode;
    // Settings an administrator can hide, as in the bar this panel replaced.
    bool shown(String key) => bind.mainGetBuildinOption(key: key) != 'Y';
    final showDisplay = shown(kOptionHideToolbarDisplaySettings);
    final showInput = canType && shown(kOptionHideToolbarKeyboardSettings);
    final mac = canType && isMac;
    final lane = FastLane.shared, room = MacRoom.shared;
    final canRoom = lane.control != 'off';
    final desktops = MacDesktops.shared;

    PanelAction press(String id, IconData icon, String label, String name,
            {bool cmd = false}) =>
        PanelAction(id, icon, label, (_) => key(name, cmd: cmd));

    return [
      (
        'Control',
        [
          if (canType)
            PanelAction(
                'keyboard', Icons.keyboard, 'Keyboard', (_) => onKeyboard()),
          if (canType && isAndroid) _flow(),
          if (showInput)
            PanelAction('touch', touch ? Icons.touch_app : Icons.mouse,
                touch ? 'Touch' : 'Pointer', (_) {
              onToggleTouchMode();
              _touch.value++;
              showToast(ffi.ffiModel.touchMode
                  ? 'Touch: tap where you want to click'
                  : 'Pointer: slide to move the pointer, tap to click');
            }),
          if (mac) _trackpad(),
          if (showInput)
            PanelAction('mouse', Icons.ads_click, 'Mouse',
                (c) => showPointerChoices(c, _left(c))),
        ]
      ),
      if (mac)
        (
          'Speed',
          [
            _lane(),
            // How small and soft a picture.
            PanelAction('fast', Icons.speed, 'Fast mode',
                (c) => showSpeedChoices(c, ffi, _left(c)),
                color: lane.fastMode ||
                        (lane.picture ?? Picture.sharp) != Picture.sharp
                    ? _lit
                    : Colors.white),
          ]
        ),
      if (mac)
        (
          'At the Mac',
          [
            _private(),
            PanelAction('camera', Icons.videocam, 'Camera',
                canRoom || room.camera ? (_) => room.toggleCamera() : null,
                color: room.camera ? _lit : Colors.white),
            PanelAction('listen', Icons.hearing, 'Listen',
                canRoom || room.mic ? (_) => room.toggleMic() : null,
                color: room.mic ? _lit : Colors.white),
          ]
        ),
      if (mac)
        (
          'Read aloud',
          [
            _audioFrom(),
            PanelAction(
                'read', Icons.play_arrow, 'Read', (_) => earshot('VK_R')),
            PanelAction('pause', Icons.pause, 'Pause', (_) => earshot('VK_P')),
            PanelAction('stop', Icons.stop, 'Stop', (_) => earshot('VK_S')),
          ]
        ),
      if (mac)
        (
          'Desktops',
          [
            PanelAction(
                'left',
                Icons.arrow_back,
                'Left',
                desktops.hasLeft
                    ? (_) => desktops.go(ffi, right: false)
                    : null),
            PanelAction(
                'right',
                Icons.arrow_forward,
                'Right',
                desktops.hasRight
                    ? (_) => desktops.go(ffi, right: true)
                    : null),
            PanelAction('all', Icons.grid_view, 'All',
                (_) => sendDesktopGestureKey(ffi, 'VK_UP')),
            PanelAction('app', Icons.filter_none, 'App',
                (_) => sendDesktopGestureKey(ffi, 'VK_DOWN')),
          ]
        ),
      if (mac)
        (
          'Shortcuts',
          [
            press('copy', Icons.copy, 'Copy', 'VK_C', cmd: true),
            press('paste', Icons.paste, 'Paste', 'VK_V', cmd: true),
            press('undo', Icons.undo, 'Undo', 'VK_Z', cmd: true),
            press('select', Icons.select_all, 'All text', 'VK_A', cmd: true),
            press('spotlight', Icons.search, 'Spotlight', 'VK_SPACE',
                cmd: true),
            press('last-app', Icons.swap_horiz, 'Last app', 'VK_TAB',
                cmd: true),
            press('enter', Icons.keyboard_return, 'Enter', 'VK_ENTER'),
            press('erase', Icons.backspace_outlined, 'Erase', 'VK_BACK'),
            press('esc', Icons.cancel_outlined, 'Esc', 'VK_ESCAPE'),
          ]
        ),
      (
        'Session',
        [
          PanelAction('customise', Icons.dashboard_customize, 'Customise',
              (_) => ScreenItems.shared.edit()),
          if (showDisplay)
            PanelAction('display', Icons.tv, 'Display', (_) => onDisplay()),
          if (showInput)
            PanelAction('gestures', Icons.help_outline, 'Gestures',
                (_) => onGestures()),
          PanelAction(
              'chat', Icons.chat_bubble_outline, 'Chat', (_) => onChat()),
          PanelAction('more', Icons.more_horiz, 'More', (_) => onMore()),
        ]
      ),
    ];
  }
}

/// How an action looks, in the panel and on the screen.
class PanelButton extends StatelessWidget {
  final PanelAction action;

  /// By itself over the Mac's picture, it needs a darker ground.
  final bool onScreen;
  const PanelButton(this.action, {Key? key, this.onScreen = false})
      : super(key: key);

  static const size = Size(54, 46);

  @override
  Widget build(BuildContext context) {
    final onTap = action.onTap;
    final c = onTap == null ? Colors.white38 : action.color;
    return SizedBox.fromSize(
      size: size,
      child: Material(
        color: onScreen
            ? Colors.black.withOpacity(0.5)
            : Colors.white.withOpacity(0.07),
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(onScreen ? 14 : 10),
            side: onScreen
                ? const BorderSide(color: Colors.white30)
                : BorderSide.none),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap == null ? null : () => onTap(context),
          child: Semantics(
            button: true,
            label: action.label,
            excludeSemantics: true,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(action.icon, size: 20, color: c),
                const SizedBox(height: 2),
                Text(action.label,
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
}
