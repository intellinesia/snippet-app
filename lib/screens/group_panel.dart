import 'package:flutter/material.dart';

import '../desk/panels/panel_parts.dart';
import '../desk/reader/reader_header.dart' show ReaderIconButton;
import '../keyboard_moves.dart';
import '../theme.dart';
import '../widgets.dart';

/// The small lead mark shown inline after a group member's name. Its layout
/// size follows the surrounding text scaler, so system text scaling keeps the
/// same proportions on desktop and phone widths.
class GroupLeadCrown extends StatelessWidget {
  const GroupLeadCrown({super.key, required this.textSize});

  final double textSize;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.textScalerOf(context).scale(textSize);
    return Semantics(
      label: 'Group lead',
      child: Tooltip(
        message: 'Group lead',
        excludeFromSemantics: true,
        child:
            AppIcon('crown', size: size, color: AppColors.accent, filled: true),
      ),
    );
  }
}

/// A member name with the lead crown immediately after the visible text. The
/// loose flexible text ellipsizes before the crown, keeping the mark visible
/// for long names without pushing it to the far edge for short names.
class GroupPanelMemberName extends StatelessWidget {
  const GroupPanelMemberName({
    super.key,
    required this.name,
    required this.style,
    this.isLead = false,
  });

  final String name;
  final TextStyle style;
  final bool isLead;

  @override
  Widget build(BuildContext context) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            fit: FlexFit.loose,
            child: Text(name,
                maxLines: 1, overflow: TextOverflow.ellipsis, style: style),
          ),
          if (isLead) ...[
            SizedBox(width: S.s6),
            GroupLeadCrown(textSize: style.fontSize ?? 14),
          ],
        ],
      );
}

/// A desktop member row, 48 high. The role sits at the right until hover or
/// keyboard focus swaps it for the remove button; tapping the row itself is
/// never destructive.
class GroupPanelMemberRow extends StatefulWidget {
  const GroupPanelMemberRow({
    super.key,
    required this.avatar,
    required this.name,
    this.role,
    this.onRemove,
  });

  final Widget avatar;
  final String name;
  final String? role;
  final VoidCallback? onRemove;

  @override
  State<GroupPanelMemberRow> createState() => _GroupPanelMemberRowState();
}

class _GroupPanelMemberRowState extends State<GroupPanelMemberRow>
    with KeyFocusMark {
  bool _hover = false;
  bool _revealed = false;

  @override
  Widget build(BuildContext context) {
    final remove = widget.onRemove;
    final show = remove != null && (_hover || keyFocus || _revealed);
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: focusChanged,
      child: MouseRegion(
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          // Touch has no hover.
          onLongPress:
              remove == null ? null : () => setState(() => _revealed = true),
          child: DeskPanelFill(
            hover: _hover || keyFocus,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 32),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                    horizontal: kPanelBleed, vertical: 4),
                child: Row(children: [
                  widget.avatar,
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(widget.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: panelText()),
                  ),
                  const SizedBox(width: 10),
                  Stack(alignment: Alignment.centerRight, children: [
                    if (widget.role != null)
                      Opacity(
                          opacity: show ? 0 : 1,
                          child:
                              Text(widget.role!, style: panelNote(size: 13.5))),
                    if (remove != null)
                      IgnorePointer(
                        ignoring: !show,
                        child: Opacity(
                          opacity: show ? 1 : 0,
                          alwaysIncludeSemantics: true,
                          child: ReaderIconButton('x',
                              size: 24,
                              iconSize: 14,
                              tooltip: 'Remove ${widget.name}',
                              onTap: remove),
                        ),
                      ),
                  ]),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
