import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../api.dart' show DaemonClient;
import '../desk/reader/artifact_stack.dart';
import '../desk/reader/picture_stack.dart' show StackItem, kStackMaxHeight;
import '../platform.dart';

/// PDFs sent with a message, by their first page: the piece an agent's PDF
/// artifacts use, at the same width. One fills the message width; several
/// are one stack on the desktop and one row to swipe on the phone. A locked
/// or broken one keeps its icon tile.
class MessagePdfStack extends StatelessWidget {
  const MessagePdfStack({
    super.key,
    required this.client,
    required this.items,
    required this.onOpen,
    this.pdfAt,
    this.end = false,
  });

  final DaemonClient client;

  /// Each PDF by where it is read from and its name.
  final List<StackItem> items;
  final void Function(StackItem item) onOpen;

  /// Where a PDF is read from, when its path is not a file on the machine.
  final PdfAt? pdfAt;

  /// On the right, under the user's own bubble.
  final bool end;

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();
    if (!kMobile) {
      final stack = ArtifactStack(
          key: const ValueKey('message-pdfs'),
          client: client,
          items: items,
          artifacts: const {},
          onOpenFile: onOpen,
          pdfAt: pdfAt);
      // From an agent, in the middle of the chat as its artifacts are; the
      // user's own sit under their bubble, as their pictures do: a column
      // as wide as the tallest page card.
      if (!end) return stack;
      return Align(
          alignment: Alignment.centerRight,
          heightFactor: 1,
          child: ConstrainedBox(
              constraints: const BoxConstraints(
                  maxWidth: kStackMaxHeight * 595 / 842 + 24),
              child: stack));
    }
    // The width an agent's artifact takes in the same chat.
    return LayoutBuilder(
      builder: (context, box) => Align(
        alignment: end ? Alignment.centerRight : Alignment.centerLeft,
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: BoxConstraints(
              maxWidth: box.maxWidth.isFinite
                  ? math.max(box.maxWidth - 24, 0.0)
                  : MediaQuery.sizeOf(context).width - 56),
          child: PhoneArtifactRow(
              key: const ValueKey('message-pdfs'),
              client: client,
              items: items,
              artifacts: const {},
              onOpenFile: onOpen,
              pdfAt: pdfAt,
              end: end),
        ),
      ),
    );
  }
}
