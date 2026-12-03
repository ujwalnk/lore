import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../audio/player_controller.dart';
import '../../models/book.dart';
import '../../providers/providers.dart';

const kMinSpeed = 0.5, kMaxSpeed = 3.0;

/// Clamps to the supported range and snaps to 0.01 steps (no float drift).
double snapSpeed(double v) => (v.clamp(kMinSpeed, kMaxSpeed).toDouble() * 100).round() / 100;

/// Sets the speed for [format]: live on the player if it is playing that
/// format, otherwise just stored for next time. Pitch is never changed.
void applySpeed(WidgetRef ref, BookFormat format, double v) {
  final s = snapSpeed(v);
  final st = ref.read(playerProvider);
  if (st.book != null && st.format == format) {
    ref.read(playerProvider.notifier).setSpeed(s);
  } else {
    ref.read(prefsProvider.notifier).update(
        (p) => format == BookFormat.readaloud ? p.copyWith(readaloudSpeed: s) : p.copyWith(audioSpeed: s));
  }
}

/// Speed slider in 0.01 steps with fine -/+ buttons.
class SpeedControl extends StatelessWidget {
  final double value;
  final ValueChanged<double> onChanged;
  const SpeedControl({super.key, required this.value, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final v = snapSpeed(value);
    return Row(children: [
      IconButton(
        icon: const Icon(Icons.remove_rounded),
        tooltip: '-0.01',
        onPressed: v <= kMinSpeed ? null : () => onChanged(snapSpeed(v - 0.01)),
      ),
      Expanded(
        child: Slider(
          min: kMinSpeed,
          max: kMaxSpeed,
          divisions: ((kMaxSpeed - kMinSpeed) * 100).round(),
          value: v,
          label: '${v.toStringAsFixed(2)}\u00d7',
          onChanged: (x) => onChanged(snapSpeed(x)),
        ),
      ),
      IconButton(
        icon: const Icon(Icons.add_rounded),
        tooltip: '+0.01',
        onPressed: v >= kMaxSpeed ? null : () => onChanged(snapSpeed(v + 0.01)),
      ),
      SizedBox(width: 56, child: Text('${v.toStringAsFixed(2)}\u00d7', textAlign: TextAlign.end)),
    ]);
  }
}

/// Bottom-sheet body for the player: live speed + quick presets.
class SpeedSheet extends ConsumerWidget {
  const SpeedSheet({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ctl = ref.read(playerProvider.notifier);
    final speed = ref.watch(playerProvider.select((s) => s.speed));
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text('Playback speed', style: Theme.of(context).textTheme.titleMedium),
          SpeedControl(value: speed, onChanged: ctl.setSpeed),
          Wrap(spacing: 8, children: [
            for (final s in const [0.75, 1.0, 1.25, 1.5, 1.75, 2.0, 2.5, 3.0])
              ActionChip(label: Text('$s\u00d7'), onPressed: () => ctl.setSpeed(s)),
          ]),
        ]),
      ),
    );
  }
}
