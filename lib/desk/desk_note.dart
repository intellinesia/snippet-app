import 'package:flutter/material.dart';

import '../desk_tokens.dart';
import '../theme.dart';
import '../widgets.dart' show AppIcon;

/// The one empty or failed block on desktop: a title, a line, and a button
/// where there is something to do. Pages centre it; lists use [DeskNote.list].
class DeskNote extends StatelessWidget {
  const DeskNote(this.title, this.body, {super.key, this.action, this.icon})
      : _top = null;

  const DeskNote.list(this.title, this.body,
      {super.key, this.action, this.icon})
      : _top = 160;

  final String title;
  final String? body;
  final Widget? action;

  /// A soft mark above the title, so an empty place reads as meant.
  final String? icon;
  final double? _top;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // Rebuild on theme change
    final top = _top;
    final note = SingleChildScrollView(
      padding: top == null
          ? const EdgeInsets.all(24)
          : EdgeInsets.fromLTRB(26, top, 20, 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 360),
        child: Semantics(
          liveRegion: true,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            if (icon != null) ...[
              ExcludeSemantics(
                child: Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: AppColors.fg1.withValues(alpha: 0.06),
                    shape: BoxShape.circle,
                  ),
                  alignment: Alignment.center,
                  child: AppIcon(icon!, size: 19, color: AppColors.fg2),
                ),
              ),
              const SizedBox(height: 14),
            ],
            Semantics(
              header: true,
              child: Text(title,
                  textAlign: TextAlign.center,
                  style: sans(15.5, height: 22 / 15.5, color: Desk.listText)
                      .copyWith(fontWeight: FontWeight.w500)),
            ),
            if (body != null) ...[
              const SizedBox(height: 3),
              Text(body!,
                  textAlign: TextAlign.center,
                  style:
                      sans(13.5, height: 20 / 13.5, color: Desk.secondText)),
            ],
            if (action != null) ...[const SizedBox(height: 16), action!],
          ]),
        ),
      ),
    );
    return top == null
        ? Center(child: note)
        : Align(alignment: Alignment.topCenter, heightFactor: 1, child: note);
  }
}
