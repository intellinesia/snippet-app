import 'package:flutter/material.dart';

import 'components.dart';
import 'platform.dart';
import 'theme.dart';
import 'widgets.dart' show AppIcon, PressKind, Pressable;

class TranscriptCard extends StatelessWidget {
  const TranscriptCard({
    super.key,
    required this.kind,
    this.icon,
    this.leading,
    this.status,
    this.tone = Tone.neutral,
    this.title,
    this.body,
    this.child,
    this.footer,
    this.onTap,
  });

  final String kind;
  final String? icon;
  final Widget? leading;
  final String? status;
  final Tone tone;
  final String? title;
  final String? body;
  final Widget? child;
  final Widget? footer;
  final VoidCallback? onTap;

  static double get titleSize => kMobile ? 14 : 13;
  static double get bodySize => kMobile ? 13.5 : 12.5;
  static double get metaSize => kMobile ? 12 : 11.5;
  static TextStyle get bodyStyle =>
      sans(bodySize, height: 1.4, color: AppColors.fg2);

  @override
  Widget build(BuildContext context) {
    final (fg, _) = toneColors(tone);
    final title = this.title?.trim() ?? '';
    final body = this.body?.trim() ?? '';
    final pad = kMobile
        ? EdgeInsets.fromLTRB(S.s12, S.of(9), S.s12, S.of(10))
        : const EdgeInsets.fromLTRB(12, 9, 12, 10);
    final content = Padding(
      padding: pad,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(children: [
            if (leading != null) ...[
              leading!,
              SizedBox(width: S.s8),
            ] else if (icon != null) ...[
              AppIcon(icon!,
                  size: 12, color: tone == Tone.neutral ? AppColors.fg3 : fg),
              SizedBox(width: S.s6),
            ],
            Expanded(
              child: Text(kind,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: sans(TranscriptCard.metaSize, color: AppColors.fg3)),
            ),
            if (status != null && status!.isNotEmpty) ...[
              SizedBox(width: S.s8),
              CardStatus(status!, tone: tone),
            ],
          ]),
          if (title.isNotEmpty) ...[
            SizedBox(height: S.s4),
            Text(title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: sans(TranscriptCard.titleSize,
                    weight: W.label, height: 1.3, color: AppColors.fg1)),
          ],
          if (body.isNotEmpty) ...[
            SizedBox(height: title.isEmpty ? S.s4 : S.s6),
            Text(body, style: TranscriptCard.bodyStyle),
          ],
          if (child != null) ...[
            SizedBox(height: S.s8),
            child!,
          ],
          if (footer != null) ...[
            SizedBox(height: S.s8),
            footer!,
          ],
        ],
      ),
    );
    return Padding(
      padding: EdgeInsets.symmetric(vertical: S.of(3)),
      child: Material(
        // On the phone's surface1 chat sheet a surface1 card disappears.
        color: kMobile ? AppColors.surface2 : AppColors.surface1,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(kMobile ? R.card : 8),
          side: kMobile ? BorderSide.none : BorderSide(color: AppColors.border),
        ),
        clipBehavior: Clip.antiAlias,
        child: onTap == null
            ? content
            : Pressable(
                kind: PressKind.card,
                radius: kMobile ? 10 : 8,
                child: InkWell(onTap: onTap, child: content)),
      ),
    );
  }
}

class CardStatus extends StatelessWidget {
  const CardStatus(this.label, {super.key, this.tone = Tone.neutral});
  final String label;
  final Tone tone;

  @override
  Widget build(BuildContext context) {
    final fg = tone == Tone.neutral ? AppColors.fg3 : toneColors(tone).$1;
    return Text(label,
        maxLines: 1,
        style: sans(TranscriptCard.metaSize, weight: W.label, color: fg));
  }
}
