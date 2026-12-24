import 'package:flutter/material.dart';

import '../desk/desk_lines.dart' show DeskAct;
import '../platform.dart';
import '../theme.dart';
import '../widgets.dart' show AppIcon;
import 'agent_cluster.dart';
import '../mochi.dart';

/// Empty chat: who you are talking to, at the optical centre of the pane, with
/// what they do as chips. Phones add starters just above the composer.
class ChatEmptyIntro extends StatelessWidget {
  const ChatEmptyIntro({
    super.key,
    required this.ids,
    required this.name,
    this.purpose = '',
    this.skills = const [],
    required this.note,
    this.suggestions = const [],
    this.onSuggest,
    this.onRefresh,
    this.stale = false,
  });

  final List<String> ids;
  final String name;

  /// One line under the name: a role or who is in the group.
  final String purpose;

  /// What the agent does; the first three show, the rest fold into "+N more".
  final List<String> skills;
  final String note;

  /// Phone: rows that drop a starter into the composer as a draft.
  final List<String> suggestions;
  final ValueChanged<String>? onSuggest;

  /// Desktop, which has no pull to refresh.
  final VoidCallback? onRefresh;

  /// The last refresh failed, so newer messages may be missing.
  final bool stale;

  static const _shown = 3;

  Widget _avatar(double size) => ids.length > 1
      ? AgentCluster(ids: ids, size: size)
      : AgentMochi(ids.isEmpty ? '' : ids.first, size: size);

  Widget _chip(String text, {bool muted = false}) => Container(
        padding: EdgeInsets.symmetric(
            horizontal: kMobile ? 12 : 10, vertical: kMobile ? 6 : 4),
        decoration: BoxDecoration(
            color: muted ? null : AppColors.surface1,
            borderRadius: BorderRadius.circular(999)),
        child: Text(text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: sans(kMobile ? 13.5 : 12,
                color: muted ? AppColors.fg3 : AppColors.fg2)),
      );

  Widget? _chips() {
    if (skills.isEmpty) return null;
    final more = skills.length - _shown;
    return Wrap(
      alignment: WrapAlignment.center,
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final s in skills.take(_shown)) _chip(s),
        if (more > 0) _chip('+$more more', muted: true),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    if (kMobile) return _phone();
    final chips = _chips();
    return Align(
      alignment: const Alignment(0, -0.18),
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 380),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            _avatar(64),
            const SizedBox(height: 14),
            Text(name,
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: sans(17, weight: FontWeight.w500, color: AppColors.fg1)),
            if (purpose.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(purpose,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: sans(13, height: 1.5, color: AppColors.fg3)),
            ],
            if (chips != null) ...[const SizedBox(height: 12), chips],
            const SizedBox(height: 14),
            Text(note,
                textAlign: TextAlign.center,
                style: sans(12.5, color: AppColors.fg3)),
            if (onRefresh != null) ...[
              const SizedBox(height: 14),
              if (stale) ...[
                Semantics(
                  liveRegion: true,
                  child: Text("Couldn't load new messages",
                      textAlign: TextAlign.center,
                      style: sans(12.5, color: AppColors.fg2)),
                ),
                const SizedBox(height: 8),
              ],
              DeskAct(stale ? 'Retry' : 'Refresh', onTap: onRefresh),
            ],
          ]),
        ),
      ),
    );
  }

  Widget _starter(String text) => Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Semantics(
          button: true,
          label: text,
          excludeSemantics: true,
          child: Material(
            color: AppColors.surface1,
            borderRadius: BorderRadius.circular(14),
            child: InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: onSuggest == null ? null : () => onSuggest!(text),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                  child: Row(children: [
                    Expanded(
                      child: Text(text, style: sans(15, color: AppColors.fg2)),
                    ),
                    const SizedBox(width: 8),
                    AppIcon('arrow-right', size: 18, color: AppColors.fg3),
                  ]),
                ),
              ),
            ),
          ),
        ),
      );

  Widget _phone() {
    final chips = _chips();
    // The floating header covers the top of the body, so the block centres in
    // what is left below it rather than in the whole pane.
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 64, 16, 8),
      child: Column(children: [
        Expanded(
          child: Align(
            alignment: const Alignment(0, -0.12),
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                _avatar(88),
                const SizedBox(height: 18),
                Text(name,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: sans(22, height: 1.25, color: AppColors.fg1)),
                if (purpose.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 24),
                    child: Text(purpose,
                        textAlign: TextAlign.center,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: sans(15, height: 1.4, color: AppColors.fg3)),
                  ),
                ],
                if (chips != null) ...[
                  const SizedBox(height: 14),
                  Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: chips),
                ],
                if (suggestions.isEmpty) ...[
                  const SizedBox(height: 14),
                  Text(note,
                      textAlign: TextAlign.center,
                      style: sans(13, color: AppColors.fg3)),
                ],
              ]),
            ),
          ),
        ),
        if (suggestions.isNotEmpty) ...[
          Align(
            alignment: Alignment.centerLeft,
            child: Padding(
              padding: const EdgeInsets.only(left: 4, bottom: 2),
              child: Text('Try asking',
                  style: sans(13, color: AppColors.fg3)),
            ),
          ),
          for (final t in suggestions) _starter(t),
        ],
      ]),
    );
  }
}
