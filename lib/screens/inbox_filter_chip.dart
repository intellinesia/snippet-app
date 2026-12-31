import 'package:flutter/material.dart';

import '../tap_detector.dart';
import '../theme.dart';
import '../fill_decoration.dart';

/// A quiet filter tab with its count, for the Artifacts page header.
class InboxFilterChip extends StatefulWidget {
  const InboxFilterChip(
      {super.key,
      required this.label,
      required this.count,
      required this.selected,
      required this.onTap});
  final String label;
  final int count;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<InboxFilterChip> createState() => _InboxFilterChipState();
}

class _InboxFilterChipState extends State<InboxFilterChip> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final on = widget.selected;
    return Semantics(
      button: true,
      selected: on,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: TapDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 100),
            height: 26,
            padding: const EdgeInsets.symmetric(horizontal: 9),
            alignment: Alignment.center,
            decoration: FillDecoration(
              color: on
                  ? AppColors.surface3
                  : _hover
                      ? AppColors.surface2
                      : Colors.transparent,
              borderRadius: BorderRadius.circular(R.of(6)),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Text(widget.label,
                  style: sans(12.5,
                      weight: W.label,
                      color: on ? AppColors.fg1 : AppColors.fg3)),
              if (widget.count > 0) ...[
                const SizedBox(width: 6),
                Text('${widget.count}',
                    style: sans(12,
                        color: on ? AppColors.fg2 : AppColors.fgDisabled,
                        tabular: true)),
              ],
            ]),
          ),
        ),
      ),
    );
  }
}
