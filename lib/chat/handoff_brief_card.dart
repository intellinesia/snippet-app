import 'package:flutter/material.dart';

import '../api.dart' show DaemonClient;
import 'brief_disclosure.dart';
import 'fold_card.dart';
import 'item_reader.dart';
import 'message_items.dart' show MessageItemSurface;

/// The brief that came with a handoff: one line until opened.
class HandoffBriefCard extends StatelessWidget {
  const HandoffBriefCard(
      {super.key,
      required this.body,
      this.client,
      this.meta,
      this.eventId,
      this.surface = MessageItemSurface.message});
  final String body;

  /// The brief's items; without a client its links stay plain words.
  final DaemonClient? client;
  final Object? meta;
  final String? eventId;
  final MessageItemSurface surface;

  @override
  Widget build(BuildContext context) {
    final brief = BriefBody(body: body, style: FoldCard.bodyStyle);
    return FoldCard(
      icon: 'inbox',
      kind: 'Handoff',
      text: firstWords(body),
      more: moreThanFirstWords(body),
      body: (_) => switch (client) {
        final client? => WithItems(
            items: MessageItems(
                client: client, meta: meta, ownerId: eventId, surface: surface),
            child: brief),
        null => brief,
      },
    );
  }
}
