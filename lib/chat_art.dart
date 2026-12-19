import 'package:flutter/material.dart';

import 'theme.dart';

/// The picture behind an empty new chat: snippet's own characters in a
/// dithered pixel-print scene, drawn by tool/make_snippet_art.py. Pixels
/// stay sharp when it is scaled.
///
/// [fadeTo] fades the lower part of the picture into that colour, for a
/// screen where the picture fills only the top.
class ChatArt extends StatelessWidget {
  const ChatArt({super.key, this.fadeTo, this.alignment = Alignment.center});

  static const asset = 'assets/art/snippet.png';

  final Color? fadeTo;
  final Alignment alignment;

  @override
  Widget build(BuildContext context) {
    final dark = AppColors.bg.computeLuminance() <= 0.18;
    return Stack(fit: StackFit.expand, children: [
      Image.asset(
        asset,
        fit: BoxFit.cover,
        alignment: alignment,
        filterQuality: FilterQuality.none,
        excludeFromSemantics: true,
        gaplessPlayback: true,
        errorBuilder: (_, __, ___) => const SizedBox(),
      ),
      // In a dark look the picture dims a little so it does not glare.
      if (dark) const ColoredBox(color: Color(0x40000000)),
      if (fadeTo != null)
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              stops: const [0, 0.72, 1],
              colors: [
                fadeTo!.withValues(alpha: 0),
                fadeTo!.withValues(alpha: 0),
                fadeTo!,
              ],
            ),
          ),
        ),
    ]);
  }
}
