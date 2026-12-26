import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/mobile/widgets/earshot_link.dart';

/// The one reading button for when the panel is closed: reads the selection or the
/// paragraph under the pointer, then pauses and goes on. Hold it to stop.
class ReadButton extends StatelessWidget {
  /// Presses Earshot's shortcut with this key.
  final void Function(String key) onKey;
  const ReadButton({Key? key, required this.onKey}) : super(key: key);

  static const double size = 44;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: EarshotLink.shared,
        builder: (context, _) {
          final state = EarshotLink.shared.reading;
          final active = state != 'idle';
          final (icon, label) = switch (state) {
            'preparing' => (Icons.more_horiz, 'Pause reading'),
            'speaking' => (Icons.pause, 'Pause reading'),
            'paused' => (Icons.play_arrow, 'Go on reading'),
            _ => (Icons.volume_up, 'Read aloud'),
          };
          return Semantics(
            button: true,
            label: label,
            excludeSemantics: true,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                HapticFeedback.selectionClick();
                onKey(active ? 'VK_P' : 'VK_R');
              },
              onLongPress: active
                  ? () {
                      HapticFeedback.mediumImpact();
                      onKey('VK_S');
                    }
                  : null,
              child: Container(
                width: size,
                height: size,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: active
                      ? Colors.green.withOpacity(0.75)
                      : Colors.black.withOpacity(0.45),
                  border: Border.all(color: Colors.white38),
                ),
                child: Icon(icon, size: 22, color: Colors.white),
              ),
            ),
          );
        },
      );
}
