import 'package:flutter/material.dart';

import '../desk_tokens.dart';
import '../text_size.dart';

const double kShellTabStripHeight = 36;

/// The tab strip across the top of the reader. [tabs] fills the space left
/// of [trailing].
class ShellTabStripFrame extends StatelessWidget {
  const ShellTabStripFrame({
    super.key,
    required this.tabs,
    this.trailing = const [],
  });

  final Widget tabs;
  final List<Widget> trailing;

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    return Container(
      key: const ValueKey('shell-tab-strip'),
      height: scaledChrome(context, kShellTabStripHeight),
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: Desk.readerRing))),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
              child: Align(alignment: Alignment.centerLeft, child: tabs)),
          ...trailing,
        ],
      ),
    );
  }
}
