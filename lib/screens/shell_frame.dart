import 'package:flutter/material.dart';

import '../desk/desk_layout.dart' show kDeskLiftedRow;
import '../desk/desk_lights.dart';
import '../desk/desk_seam.dart';
import '../desk_tokens.dart';
import '../text_size.dart';

const double kShellTabStripHeight = 36;

/// The tab strip across the top of the reader. [tabs] fills the space left
/// of [trailing].
class ShellTabStripFrame extends StatelessWidget {
  const ShellTabStripFrame({
    super.key,
    required this.tabs,
    this.leading = const [],
    this.trailing = const [],
  });

  final Widget tabs;

  /// The page header's own buttons, before the tabs and after them, so the
  /// tabs and the header share one row.
  final List<Widget> leading;
  final List<Widget> trailing;

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    // A side panel is a card of its own beside the chat's: the strip stays
    // over the chat.
    return ListenableBuilder(
      listenable:
          Listenable.merge([DeskSeam.instance.panel, DeskSeam.instance.stage]),
      builder: (context, _) {
        final panel = DeskSeam.instance.panel.value;
        final reader = DeskSeam.instance.stage.value?.reader;
        final cut = panel == null ||
                reader == null ||
                (panel.right - reader.right).abs() > 2
            ? 0.0
            : (reader.right - panel.left).clamp(0.0, reader.width / 2);
        return Padding(
            padding: EdgeInsets.only(right: cut), child: _strip(context));
      },
    );
  }

  Widget _strip(BuildContext context) {
    // Beside the window buttons the row sits on the window's ground, above
    // the card, so it needs no line under it.
    final lift = DeskLift.of(context);
    return Container(
      key: const ValueKey('shell-tab-strip'),
      height: lift != null
          ? scaledChrome(context, kDeskLiftedRow)
          : scaledChrome(context,
              leading.isEmpty && trailing.isEmpty ? kShellTabStripHeight : 44),
      padding: EdgeInsets.only(left: 8 + (lift?.clear ?? 0), right: 8),
      decoration: lift != null
          ? null
          : BoxDecoration(
              border: Border(bottom: BorderSide(color: Desk.readerRing))),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final w in leading) Center(child: w),
          if (leading.isNotEmpty) const SizedBox(width: 6),
          Expanded(
              child: Align(alignment: Alignment.centerLeft, child: tabs)),
          for (final w in trailing) ...[const SizedBox(width: 4), Center(child: w)],
        ],
      ),
    );
  }
}
