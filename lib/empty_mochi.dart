import 'package:flutter/material.dart';

import 'agent_character.dart';
import 'theme.dart';

/// What an empty surface is saying; the mochi's eyes follow it.
enum EmptyMood {
  /// Nothing here yet: open eyes.
  fresh,

  /// A filter hides everything, or nobody is working: asleep.
  resting,

  /// A search found nothing: wide eyes.
  search,

  /// Something could not load: a slow blink.
  error,

  /// All caught up: happy eyes.
  done,
}

/// Reads the mood from the legacy icon and title so every existing empty
/// state picks one without touching its call site.
EmptyMood emptyMoodFor(String icon, String title) {
  final t = title.toLowerCase();
  if (icon.startsWith('alert') ||
      icon.startsWith('warning') ||
      t.startsWith("couldn't") ||
      t.startsWith('couldn’t') ||
      t.startsWith("can't") ||
      t.contains('failed') ||
      t.contains('unavailable')) {
    return EmptyMood.error;
  }
  if (icon == 'search' ||
      t.contains('no match') ||
      t.contains('no result') ||
      t.contains('matching')) {
    return EmptyMood.search;
  }
  if (icon.startsWith('check') || t.contains('clean')) return EmptyMood.done;
  if (t.startsWith('nothing') && !t.contains('yet')) return EmptyMood.resting;
  return EmptyMood.fresh;
}

/// A stable character per surface, so each empty place has its own mochi.
String emptyCharacterFor(String key) {
  var h = 17;
  for (final c in key.codeUnits) {
    h = (h * 31 + c) & 0x7FFFFFFF;
  }
  return (h % 36 + 1).toString().padLeft(2, '0');
}

AgentCharacterState _stateFor(EmptyMood m) => switch (m) {
      EmptyMood.fresh => AgentCharacterState.idle,
      EmptyMood.resting => AgentCharacterState.sleeping,
      EmptyMood.search => AgentCharacterState.needs,
      EmptyMood.error => AgentCharacterState.waiting,
      EmptyMood.done => AgentCharacterState.done,
    };

/// A mochi in greys: empty places stay quiet; only real agents keep colour.
class EmptyMochi extends StatelessWidget {
  const EmptyMochi(
      {super.key,
      required this.character,
      this.size = 96,
      this.mood = EmptyMood.fresh});

  final String character;
  final double size;
  final EmptyMood mood;

  @override
  Widget build(BuildContext context) {
    // Every character lands in the same grey band, so a navy one reads as
    // clearly as a cream one and none outshines the title.
    final light = AppColors.bg.computeLuminance() > 0.4;
    const k = 0.5;
    final o = (light ? 0.42 : 0.24) * 255;
    const r = 0.2126 * k, g = 0.7152 * k, b = 0.0722 * k;
    return ExcludeSemantics(
      child: RepaintBoundary(
        child: ColorFiltered(
          colorFilter: ColorFilter.matrix(<double>[
            r, g, b, 0, o, //
            r, g, b, 0, o, //
            r, g, b, 0, o, //
            0, 0, 0, 1, 0,
          ]),
          child: AgentCharacter(character,
              size: size, state: _stateFor(mood), staggerKey: character),
        ),
      ),
    );
  }
}
