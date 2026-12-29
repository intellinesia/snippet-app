// The index-page family (spec section 3): every tab root shares one
// structure — header band (lane 1), search capsule, one rounded sheet,
// small section labels, quiet rows (title + one meta line + one right-edge
// glyph) and a contextual composer at the bottom. Empty states follow
// section 7: a small grey mochi, a plain headline, one subline and a single
// extended FAB.
import 'package:flutter/material.dart';

import '../empty_mochi.dart';
import '../markdown_preview.dart';
import '../tap_detector.dart';
import '../platform.dart' show kTapTarget;
import '../theme.dart';
import '../widgets.dart';
import 'tokens.dart';

/// The one rounded sheet every index page sits on: surface1 with 26 top
/// corners over the darker page ground. Paint it behind the scroll view;
/// rows are plain text on it, never cards.
class MkIndexSheet extends StatelessWidget {
  const MkIndexSheet({super.key, required this.child});

  final Widget child;

  /// True under an [MkIndexSheet], so a page body can leave its own fill
  /// off and let the sheet show.
  static bool on(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<MkSheetScope>() != null;

  @override
  Widget build(BuildContext context) => Stack(fit: StackFit.expand, children: [
        DecoratedBox(
          decoration: BoxDecoration(
            color: AppColors.surface1,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
          ),
        ),
        MkSheetScope(child: child),
      ]);
}

/// A pushed phone page's body on the index sheet, clipped to its rounded
/// top, as Settings and its pages read.
class MkSubPageSheet extends StatelessWidget {
  const MkSubPageSheet({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => MkIndexSheet(
        child: ClipRRect(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
          child: child,
        ),
      );
}

/// Small section label inside the sheet: 13 in the third ink, with an
/// optional count and a right-aligned note ("13 finished today").
class MkIndexLabel extends StatelessWidget {
  const MkIndexLabel(this.label,
      {super.key, this.count, this.trailing, this.dot, this.top = 18});

  final String label;

  /// A small leading dot (amber on Needs you, the one place the user acts).
  final Color? dot;
  final int? count;
  final Widget? trailing;
  final double top;

  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.fromLTRB(24, top, 20, 2),
        child: Row(children: [
          if (dot != null) ...[
            Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(color: dot, shape: BoxShape.circle)),
            const SizedBox(width: 8),
          ],
          Flexible(
            child: count == null
                ? Text(label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: sans(13, color: AppColors.fg3))
                : Text.rich(
                    TextSpan(children: [
                      TextSpan(text: label),
                      if (count != null)
                        TextSpan(
                            text: '  $count',
                            style: TextStyle(color: AppColors.fg3)),
                    ]),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: sans(13, color: AppColors.fg3),
                  ),
          ),
          if (trailing != null) ...[
            const SizedBox(width: 8),
            trailing!,
          ],
        ]),
      );
}

/// One quiet index row: an optional leading mark, a 16 title, one 13.5 meta
/// line and one right-edge glyph. No card, no hairline — whitespace and the
/// section labels carry the structure.
class MkIndexRow extends StatelessWidget {
  const MkIndexRow({
    super.key,
    required this.title,
    this.meta,
    this.metaWidget,
    this.detail,
    this.leading,
    this.trailing,
    this.onTap,
    this.onLongPress,
    this.semanticLabel,
    this.onLeadingTap,
    this.leadingLabel,
  });

  final String title;

  /// The face as its own tap target (the agent's profile), apart from the
  /// row body (the conversation).
  final VoidCallback? onLeadingTap;
  final String? leadingLabel;

  /// Plain meta line; ignored when [metaWidget] is set.
  final String? meta;

  /// Rich meta line (mixed styles: mono branch, diff tokens).
  final InlineSpan? metaWidget;

  /// Optional short explanation underneath the status.
  final String? detail;

  /// Leading mark, centred in a 36 slot 14 before the text.
  final Widget? leading;

  /// The one right-edge glyph (state mark, hand, face).
  final Widget? trailing;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final metaStyle = sans(13.5, height: 1.35, color: AppColors.fg3);
    // Plain meta often carries an agent's last line; flatten its markdown.
    final meta = metaWidget ??
        (this.meta == null || this.meta!.isEmpty
            ? null
            : markdownPreviewSpan(this.meta!, metaStyle));
    final text = Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: sans(16, height: 1.3, color: AppColors.fg1)),
        if (meta != null) ...[
          const SizedBox(height: 2),
          Text.rich(meta,
              maxLines: 1, overflow: TextOverflow.ellipsis, style: metaStyle),
        ],
        if (detail case final value? when value.isNotEmpty) ...[
          const SizedBox(height: 2),
          Text(value,
              maxLines: 2, overflow: TextOverflow.ellipsis, style: metaStyle),
        ],
      ],
    );
    return Semantics(
      button: onTap != null,
      label: semanticLabel,
      child: ExcludeSemantics(
        excluding: onLeadingTap == null,
        child: TapDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          onLongPress: onLongPress,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 64),
            child: Padding(
              // A tappable face grows its slot to the tap target around the
              // same centre, so the face and text stay where the 36 slot put them.
              padding: EdgeInsets.fromLTRB(
                  leading != null && onLeadingTap != null
                      ? 20 - (kTapTarget - 36) / 2
                      : 20,
                  8,
                  20,
                  8),
              child: Row(children: [
                if (leading != null && onLeadingTap != null) ...[
                  Semantics(
                    button: true,
                    label: leadingLabel,
                    child: TapDetector(
                      key: const ValueKey('mk-row-leading'),
                      behavior: HitTestBehavior.opaque,
                      onTap: onLeadingTap,
                      child: SizedBox(
                          width: kTapTarget,
                          height: kTapTarget,
                          child: Center(
                              child: SizedBox(
                                  width: 36,
                                  height: 36,
                                  child: Center(child: leading)))),
                    ),
                  ),
                  SizedBox(width: 14 - (kTapTarget - 36) / 2),
                ] else if (leading != null) ...[
                  SizedBox(
                      width: 36, height: 36, child: Center(child: leading)),
                  const SizedBox(width: 14),
                ],
                Expanded(child: text),
                if (trailing != null) ...[
                  const SizedBox(width: 12),
                  trailing!,
                ],
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// The contextual composer each tab carries at the bottom: a 56 capsule in
/// surface2 with a hairline, a tonal attach circle, the hint, a tonal mic
/// and a bright end-cap send. The whole capsule is one button — it opens
/// the surface that does the real work (chat, new session, canvas, task).
class MkIndexComposer extends StatelessWidget {
  const MkIndexComposer({
    super.key,
    required this.hint,
    this.onTap,
    this.enabled = true,
  });

  /// Capsule height.
  static const double height = 56;

  /// Air between the capsule's foot and the tab bar's top edge.
  static const double dockGap = 8;

  /// Air between a list's last row and the capsule's top edge.
  static const double rowGap = 16;

  /// Room a list leaves at its foot so its last row clears the composer.
  /// Bar-relative like [MkIndexComposerDock], so it holds on both phones.
  static double clearance(BuildContext context) =>
      MediaQuery.paddingOf(context).bottom + dockGap + height + rowGap;

  /// The prompt inside the capsule ("Message Lead", "Start a session").
  final String hint;
  final VoidCallback? onTap;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    Widget circle(Widget icon, {bool primary = false, Key? faceKey}) =>
        Container(
          key: faceKey,
          width: 32,
          height: 32,
          decoration: BoxDecoration(
            color: primary ? AppColors.fg1 : AppColors.surface3,
            shape: BoxShape.circle,
          ),
          child: Center(child: icon),
        );
    return Semantics(
      button: true,
      enabled: enabled,
      label: hint,
      child: ExcludeSemantics(
        child: Opacity(
          opacity: enabled ? 1 : 0.5,
          child: TapDetector(
            key: const ValueKey('mk-index-composer'),
            behavior: HitTestBehavior.opaque,
            onTap: enabled ? onTap : null,
            child: Container(
              height: height,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              decoration: BoxDecoration(
                color: AppColors.surface2,
                borderRadius: BorderRadius.circular(28),
                border: Border.all(color: MK.hairline),
              ),
              child: Row(children: [
                circle(AppIcon('plus', size: 18, color: AppColors.fg1),
                    faceKey: const ValueKey('mk-index-plus-face')),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(hint,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: sans(16, color: AppColors.fg2)),
                ),
                circle(AppIcon('mic', size: 16, color: AppColors.fg2),
                    faceKey: const ValueKey('mk-index-mic-face')),
                const SizedBox(width: 8),
                circle(AppIcon('send', size: 16, color: AppColors.bg),
                    primary: true,
                    faceKey: const ValueKey('mk-index-send-face')),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// Positions [MkIndexComposer] just above the floating tab bar.
/// Lists under it leave [MkIndexComposer.clearance] at their foot.
///
/// Both offsets measure from the bar, not the screen: with extendBody the
/// shell's Scaffold sets the body's bottom padding to the bar's full height
/// (iPhone: 62 capsule plus bottom - 10, or 16 without a home indicator;
/// Android: 64 plus bottom + 4, or 16). The bar is always taller than the
/// system inset, so the capsule sits [MkIndexComposer.dockGap] above the
/// bar on either phone and on SE-size iPhones alike. With no bar (Artifacts)
/// the padding is the system inset and the capsule clears the home
/// indicator by the same gap.
class MkIndexComposerDock extends StatelessWidget {
  const MkIndexComposerDock({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    // The docked bar takes its own height out of the body, so the padding
    // left here is only the system inset (none when the bar is present).
    final bottom = MediaQuery.paddingOf(context).bottom;
    return Positioned(
      left: 12,
      right: 12,
      bottom: bottom + MkIndexComposer.dockGap,
      child: child,
    );
  }
}

/// The empty-state action: one extended FAB — bright fill, dark label,
/// optional leading glyph, hugging its text.
class MkExtendedFab extends StatelessWidget {
  const MkExtendedFab({
    super.key,
    required this.label,
    this.icon,
    this.onTap,
  });

  final String label;
  final String? icon;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: label,
        child: ExcludeSemantics(
          child: TapDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onTap,
            child: Container(
              constraints: const BoxConstraints(minHeight: 48),
              padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 10),
              decoration: BoxDecoration(
                color: AppColors.fg1,
                borderRadius: BorderRadius.circular(24),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                if (icon != null) ...[
                  AppIcon(icon!, size: 18, color: AppColors.bg),
                  const SizedBox(width: 8),
                ],
                // Large text wraps rather than spilling past the pill.
                Flexible(
                  child: Text(label,
                      textAlign: TextAlign.center,
                      style: sans(15, weight: W.label, color: AppColors.bg)),
                ),
              ]),
            ),
          ),
        ),
      );
}

/// Section 7 empty state for index pages: a small grey mochi, a plain
/// headline, one subline and a single extended FAB. Centred in the space
/// the list leaves under the header.
class MkIndexEmpty extends StatelessWidget {
  const MkIndexEmpty({
    super.key,
    required this.title,
    this.body,
    this.actionLabel,
    this.onAction,
    this.actionKey,
    this.mood = EmptyMood.fresh,
    this.character,
    this.quiet = false,
  });

  final String title;
  final String? body;
  final String? actionLabel;
  final VoidCallback? onAction;
  final Key? actionKey;

  /// A way back rather than a creation (Show all on an empty filter): the
  /// soft grey pill instead of the light one.
  final bool quiet;
  final EmptyMood mood;
  final String? character;

  @override
  Widget build(BuildContext context) {
    final cid = character ?? emptyCharacterFor(title);
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          EmptyMochi(character: cid, size: 72, mood: mood),
          const SizedBox(height: 18),
          Semantics(
            header: true,
            child: Text(title,
                textAlign: TextAlign.center,
                style: sans(20,
                    weight: W.label, height: 1.25, color: AppColors.fg1)),
          ),
          if (body != null) ...[
            const SizedBox(height: 6),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 300),
              child: Text(body!,
                  textAlign: TextAlign.center,
                  style: sans(15, height: 1.4, color: AppColors.fg3)),
            ),
          ],
          if (actionLabel != null) ...[
            const SizedBox(height: 22),
            quiet
                ? StateButton(actionLabel!, key: actionKey, onTap: onAction)
                : MkExtendedFab(
                    key: actionKey, label: actionLabel!, onTap: onAction),
          ],
        ]),
      ),
    );
  }
}

/// Settings grouping (spec section 3): a rounded block whose rows are
/// separated by 2pt seams of page ground, never hairlines.
class MkSeamBlock extends StatelessWidget {
  const MkSeamBlock({super.key, this.header, required this.children});

  final String? header;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    const r = Radius.circular(20);
    const s = Radius.circular(4);
    BorderRadius seg(int i, int n) =>
        BorderRadius.vertical(top: i == 0 ? r : s, bottom: i == n - 1 ? r : s);
    final n = children.length;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (header != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 22, 24, 8),
            child: Text(header!, style: sans(13, color: AppColors.fg3)),
          ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Column(children: [
            for (var i = 0; i < n; i++) ...[
              if (i > 0) const SizedBox(height: 2),
              ClipRRect(
                borderRadius: seg(i, n),
                child: ColoredBox(
                    color: mkTileFill(context), child: children[i]),
              ),
            ],
          ]),
        ),
      ],
    );
  }
}

/// A single-line settings row: bare icon, label, the real value at the
/// right edge (Connected, usage, counts, System). No chevron.
class MkSeamRow extends StatelessWidget {
  const MkSeamRow({
    super.key,
    required this.label,
    required this.icon,
    this.value,
    this.onTap,
  });

  final String label;
  final String icon;
  final String? value;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final v = value == null || value!.isEmpty ? null : value!;
    return Semantics(
      button: onTap != null,
      label: v == null ? label : '$label, $v',
      excludeSemantics: true,
      child: TapDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 60),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18),
            child: Row(children: [
              AppIcon(icon, size: 22, color: AppColors.fg1),
              const SizedBox(width: 16),
              Expanded(
                child: Text(label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: sans(16.5, color: AppColors.fg1)),
              ),
              if (v != null) ...[
                const SizedBox(width: 12),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 150),
                  child: Text(v,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.right,
                      style: sans(15, color: AppColors.fg3, tabular: true)),
                ),
              ],
            ]),
          ),
        ),
      ),
    );
  }
}
