import 'package:flutter/material.dart';

import 'theme.dart';

/// The picture behind an empty new chat: snippet's own characters in a
/// dithered pixel-print scene, drawn by tool/make_snippet_art.py. Pixels
/// stay sharp when it is scaled.
class ChatArt extends StatelessWidget {
  const ChatArt({super.key});

  static const asset = 'assets/art/snippet.png';

  @override
  Widget build(BuildContext context) {
    final dark = AppColors.bg.computeLuminance() <= 0.18;
    return Stack(fit: StackFit.expand, children: [
      Image.asset(
        asset,
        fit: BoxFit.cover,
        filterQuality: FilterQuality.none,
        excludeFromSemantics: true,
        gaplessPlayback: true,
        errorBuilder: (_, __, ___) => const SizedBox(),
      ),
      // In a dark look the picture dims a little so it does not glare.
      if (dark) const ColoredBox(color: Color(0x40000000)),
    ]);
  }
}
