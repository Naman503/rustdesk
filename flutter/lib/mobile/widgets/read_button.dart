import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/mobile/widgets/earshot_link.dart';

/// Play and Stop for reading aloud, for when the panel is closed. Play reads the
/// selection or the paragraph under the pointer (or goes on if paused); it's green while
/// reading. Stop goes grey when nothing is being read.
class ReadButtons extends StatelessWidget {
  /// Presses Earshot's shortcut with this key.
  final void Function(String key) onKey;
  const ReadButtons({Key? key, required this.onKey}) : super(key: key);

  static const double size = 42;
  static const double height = size * 2 + 8;

  Widget _button(IconData icon, String label, VoidCallback? onTap,
          {bool lit = false}) =>
      Semantics(
        button: true,
        enabled: onTap != null,
        label: label,
        excludeSemantics: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          // Off, it still takes the tap, so that it doesn't click the Mac.
          onTap: () {
            if (onTap == null) return;
            HapticFeedback.selectionClick();
            onTap();
          },
          child: Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: lit
                  ? Colors.green.withOpacity(0.75)
                  : Colors.black.withOpacity(onTap == null ? 0.2 : 0.45),
              border: Border.all(
                  color: onTap == null ? Colors.white12 : Colors.white38),
            ),
            child: Icon(icon,
                size: 22, color: onTap == null ? Colors.white24 : Colors.white),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: EarshotLink.shared,
        builder: (context, _) {
          final link = EarshotLink.shared;
          final paused = link.reading == 'paused';
          final active = link.reading != 'idle';
          return Column(mainAxisSize: MainAxisSize.min, children: [
            _button(
                link.reading == 'preparing'
                    ? Icons.more_horiz
                    : Icons.play_arrow,
                paused ? 'Go on reading' : 'Read aloud',
                () => onKey(paused ? 'VK_P' : 'VK_R'),
                lit: active && !paused),
            const SizedBox(height: 8),
            // Without Earshot's word on it, Stop stays usable.
            _button(Icons.stop, 'Stop reading',
                active || !link.connected ? () => onKey('VK_S') : null),
          ]);
        },
      );
}
