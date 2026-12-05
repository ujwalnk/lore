import 'package:flutter/material.dart';

const kMinSkipSeconds = 5, kMaxSkipSeconds = 120;

/// Rewind / forward button that shows its length in the arrow, so it stays
/// correct for any value chosen in Settings (the stock icons only exist for 5, 10, 30).
class SkipButton extends StatelessWidget {
  final bool forward;
  final int seconds;
  final VoidCallback? onPressed;
  final double size;

  /// Icon colour when the host has its own palette (the reader). Null = theme.
  final Color? color;
  const SkipButton({super.key, required this.forward, required this.seconds, required this.onPressed, this.size = 24, this.color});

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: '${forward ? 'Forward' : 'Back'} $seconds seconds',
      onPressed: onPressed,
      iconSize: size,
      icon: Builder(builder: (context) {
        final c = color ?? IconTheme.of(context).color;
        Widget arrow = Icon(Icons.replay_rounded, size: size, color: c);
        if (forward) arrow = Transform.flip(flipX: true, child: arrow);
        return Stack(alignment: Alignment.center, children: [
          arrow,
          Padding(
            padding: EdgeInsets.only(top: size * .1),
            child: Text(
              '$seconds',
              style: TextStyle(fontSize: size * (seconds >= 100 ? .26 : .34), fontWeight: FontWeight.w700, height: 1, color: c),
            ),
          ),
        ]);
      }),
    );
  }
}
