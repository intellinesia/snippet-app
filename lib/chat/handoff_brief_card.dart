import 'package:flutter/material.dart';

import 'brief_disclosure.dart';
import 'fold_card.dart';

/// The brief that came with a handoff: one line until opened.
class HandoffBriefCard extends StatelessWidget {
  const HandoffBriefCard({super.key, required this.body});
  final String body;

  @override
  Widget build(BuildContext context) => FoldCard(
        icon: 'inbox',
        kind: 'Handoff',
        text: firstWords(body),
        more: moreThanFirstWords(body),
        body: (_) => BriefBody(body: body, style: FoldCard.bodyStyle),
      );
}
