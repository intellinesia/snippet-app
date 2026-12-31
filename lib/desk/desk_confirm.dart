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
