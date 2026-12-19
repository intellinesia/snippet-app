import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'agent_character.dart';

export 'agent_character.dart';

final agentCharacters = ValueNotifier<Map<String, String>>(const {});

String? agentCharacterFor(String agentId) => agentCharacters.value[agentId];

/// Mirrors the daemon's `default_agent_character` (FNV-1a over the id, 01 and
/// 14 reserved) so an agent looks the same before its row has loaded.
String defaultAgentCharacter(String agentId) {
  switch (agentId) {
    case 'lead':
      return '14';
    case 'snippet':
    case '':
      return '01';
  }
  var h = BigInt.parse('cbf29ce484222325', radix: 16);
  final prime = BigInt.parse('100000001b3', radix: 16);
  final mask = (BigInt.one << 64) - BigInt.one;
  for (final b in _utf8(agentId)) {
    h = ((h ^ BigInt.from(b)) * prime) & mask;
  }
  final pool = [
    for (var n = 1; n <= 36; n++)
      if (n != 1 && n != 14) n
  ];
  final n = pool[(h % BigInt.from(pool.length)).toInt()];
  return n.toString().padLeft(2, '0');
}

List<int> _utf8(String s) => const Utf8Codec().encode(s);

/// Session id -> the agent working there, kept from the last session list so
/// surfaces without the list (notifications) still show the right character.
final Map<String, String> sessionAgents = {};

/// The character an agent shows: its stored pick, else the daemon's default.
String characterForAgent(String agentId) =>
    agentCharacterFor(agentId) ?? defaultAgentCharacter(agentId);

/// The agent's character colour, for tinting its chat; null until the roster loads.
Color? agentTintFor(String agentId) =>
    CharacterRoster.current?.character(characterForAgent(agentId))?.color;

void rememberAgentCharacters(Iterable<(String, String?)> agents) {
  final next = <String, String>{};
  for (final (id, character) in agents) {
    final trimmed = character?.trim();
    if (trimmed != null && trimmed.isNotEmpty) next[id] = trimmed;
  }
  if (!mapEquals(next, agentCharacters.value)) agentCharacters.value = next;
}

void setRememberedAgentCharacter(String id, String? character) {
  final next = Map<String, String>.of(agentCharacters.value);
  final trimmed = character?.trim();
  if (trimmed == null || trimmed.isEmpty) {
    next.remove(id);
  } else {
    next[id] = trimmed;
  }
  agentCharacters.value = next;
}

/// Avatar size for a list row: about two thirds of the row height, so the
/// mark reads as part of the row rather than a speck in it.
double rowAvatarSize(double rowHeight, {double min = 14, double max = 44}) =>
    (rowHeight * 0.66).roundToDouble().clamp(min, max).toDouble();

/// An agent's character, kept in step with the remembered picks.
/// The round tile behind a character: its own hue, flipped in lightness so
/// the character stands out. A bright character sits on a deep tile and a
/// strong one on a soft tint of itself.
Color tileForCharacterColor(Color c) {
  final hsl = HSLColor.fromColor(c);
  if (c.computeLuminance() > 0.42) {
    return hsl
        .withSaturation((hsl.saturation * 0.55).clamp(0.0, 0.5))
        .withLightness(0.27)
        .toColor();
  }
  return hsl
      .withSaturation((hsl.saturation * 0.8).clamp(0.0, 0.75))
      .withLightness(0.86)
      .toColor();
}

/// The tile's outline: a square with slightly rounded corners.
ShapeBorder agentTileBorder(double size, {BorderSide side = BorderSide.none}) =>
    RoundedRectangleBorder(
        side: side,
        borderRadius: BorderRadius.all(Radius.circular(size * 0.26)));

/// The agent's tile colour; null until the roster loads.
Color? agentTileFor(String agentId) {
  final c = agentTintFor(agentId);
  return c == null ? null : tileForCharacterColor(c);
}

class AgentMochi extends StatelessWidget {
  const AgentMochi(this.agentId,
      {super.key,
      this.size = 18,
      this.state = AgentCharacterState.idle,
      this.badge,
      this.tile = true});

  final String agentId;
  final double size;
  final AgentCharacterState state;
  final String? badge;

  /// Sits the character on a round tile in a colour matched to it.
  final bool tile;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
        valueListenable: agentCharacters,
        builder: (_, __, ___) {
          final fill = tile ? agentTileFor(agentId) : null;
          if (fill == null) {
            return AgentCharacter(
              characterForAgent(agentId),
              size: size,
              state: state,
              staggerKey: agentId,
              badge: badge,
            );
          }
          final inner = size * 0.74;
          final shape = agentTileBorder(size);
          return SizedBox.square(
            dimension: size,
            child: ClipPath(
              clipper: ShapeBorderClipper(shape: shape),
              child: DecoratedBox(
              decoration: ShapeDecoration(color: fill, shape: shape),
              child: Padding(
                padding: EdgeInsets.only(top: size * 0.15),
                child: Align(
                  alignment: Alignment.topCenter,
                  child: AgentCharacter(
                    characterForAgent(agentId),
                    size: inner,
                    state: state,
                    staggerKey: agentId,
                    badge: badge,
                  ),
                ),
              ),
            ),
            ),
          );
        },
      );
}
