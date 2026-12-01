import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

const String kAppleColorEmojiFont = 'Apple Color Emoji';
const String kSegoeColorEmojiFont = 'Segoe UI Emoji';
const String kNotoColorEmojiFont = 'Noto Color Emoji';
const String kAndroidColorEmojiFont = 'Android Emoji';

const List<String> _colorEmojiFonts = [
  kAppleColorEmojiFont,
  kSegoeColorEmojiFont,
  kNotoColorEmojiFont,
  kAndroidColorEmojiFont,
];

List<String> emojiFontFamilies({TargetPlatform? platform}) {
  final target = platform ?? defaultTargetPlatform;
  final preferred = kIsWeb
      ? _colorEmojiFonts
      : switch (target) {
          TargetPlatform.iOS || TargetPlatform.macOS => const [
              kAppleColorEmojiFont
            ],
          TargetPlatform.windows => const [kSegoeColorEmojiFont],
          TargetPlatform.android => const [
              kNotoColorEmojiFont,
              kAndroidColorEmojiFont,
            ],
          TargetPlatform.linux => const [kNotoColorEmojiFont],
          _ => _colorEmojiFonts,
        };
  return List.unmodifiable([
    ...preferred,
    for (final family in _colorEmojiFonts)
      if (!preferred.contains(family)) family,
  ]);
}

TextStyle emojiTextStyle(double size, {double height = 1.1}) {
  final families = emojiFontFamilies();
  return TextStyle(
    fontFamily: families.first,
    fontFamilyFallback: families.sublist(1),
    fontSize: size,
    fontWeight: FontWeight.w400,
    height: height,
  );
}
