import 'package:flutter/material.dart';

import '../desk_tokens.dart';
import '../theme.dart';
import 'desk_lines.dart';

/// Asks before something that cannot be undone. Enter and Escape both keep
/// things as they are until focus moves to [act].
Future<bool> confirmDesk(
  BuildContext context, {
  required String title,
  String? body,
  required String keep,
  required String act,
}) async =>
    await showDialog<bool>(
      context: context,
      barrierColor: Desk.paletteScrim,
      builder: (context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: Material(
              type: MaterialType.transparency,
              child: Semantics(
                scopesRoute: true,
                namesRoute: true,
                explicitChildNodes: true,
                label: title,
                child: Container(
                  key: const ValueKey('desk-confirm'),
                  padding: const EdgeInsets.all(22),
                  decoration: BoxDecoration(
                    color: AppColors.surface1,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: AppColors.border2),
                    boxShadow: Desk.paletteShadow,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(title,
                          style: sans(16,
                              height: 22 / 16,
                              weight: W.label,
                              color: AppColors.fg1)),
                      if (body != null) ...[
                        const SizedBox(height: 6),
                        Text(body, style: deskLineText(color: AppColors.fg2)),
                      ],
                      const SizedBox(height: 24),
                      Wrap(
                        alignment: WrapAlignment.end,
                        spacing: 16,
                        runSpacing: 10,
                        children: [
                          DeskAct(keep,
                              autofocus: true,
                              onTap: () => Navigator.pop(context, false)),
                          DeskAct(act,
                              danger: true,
                              onTap: () => Navigator.pop(context, true)),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ) ??
    false;

/// Opens a desktop dialog. The page behind stays as it was. Escape and a
/// click outside are left to [builder]'s [DeskDialog], so a form can ask
/// before it drops what was typed.
Future<T?> showDeskDialog<T>(BuildContext context,
        {required String label, required WidgetBuilder builder}) =>
    showGeneralDialog<T>(
      context: context,
      useRootNavigator: true,
      barrierDismissible: false,
      barrierLabel: label,
      barrierColor: Desk.paletteScrim,
      transitionDuration: reduceMotion(context)
          ? const Duration(milliseconds: 1)
          : Motion.open,
      pageBuilder: (ctx, _, __) => builder(ctx),
      transitionBuilder: (_, anim, __, child) => FadeTransition(
        opacity: CurvedAnimation(
            parent: anim, curve: Motion.enter, reverseCurve: Motion.reverse),
        child: child,
      ),
    );

/// The card of a desktop dialog, as [confirmDesk] draws it: centred, with
/// the same ground, corners, edge and shadow. A click outside calls
/// [onOutside]. On a short window it keeps a margin and its own content
/// scrolls.
class DeskDialog extends StatelessWidget {
  const DeskDialog({
    super.key,
    required this.label,
    required this.onOutside,
    required this.child,
    this.maxWidth = 480,
  });
  final String label;
  final VoidCallback onOutside;
  final Widget child;
  final double maxWidth;

  @override
  Widget build(BuildContext context) => Stack(children: [
        Positioned.fill(
          child: GestureDetector(
            key: const ValueKey('desk-dialog-outside'),
            behavior: HitTestBehavior.opaque,
            onTap: onOutside,
          ),
        ),
        Center(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: maxWidth),
              child: Material(
                type: MaterialType.transparency,
                child: Semantics(
                  scopesRoute: true,
                  namesRoute: true,
                  explicitChildNodes: true,
                  label: label,
                  child: Container(
                    key: const ValueKey('desk-dialog'),
                    clipBehavior: Clip.antiAlias,
                    decoration: BoxDecoration(
                      color: AppColors.surface1,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: AppColors.border2),
                      boxShadow: Desk.paletteShadow,
                    ),
                    child: child,
                  ),
                ),
              ),
            ),
          ),
        ),
      ]);
}
