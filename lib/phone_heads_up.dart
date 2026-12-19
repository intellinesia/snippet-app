import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';

import 'mobile_kit.dart' show MK;
import 'components.dart' show Spinner;
import 'mochi.dart';
import 'notification_banner.dart';
import 'notification_card.dart' show CardAction, cardActionFor;
import 'session_quick_send.dart';
import 'tap_detector.dart';
import 'theme.dart';
import 'toast.dart';
import 'vault_approval_sheet.dart';

/// The phone's one in-app notification: a slim black pill at the top, in
/// the style of the system's live activities. Face, who and a word; a "+N"
/// when more are queued. An update opens on tap. An ask, an approval or a
/// vault request grows the pill into a card on tap, with the whole message
/// and its answers inside. Swipe up or sideways dismisses.
///
/// A vault approval only announces itself with one Review button: secrets are
/// released from the focused sheet, never from the banner.
class PhoneHeadsUp extends StatefulWidget {
  const PhoneHeadsUp({
    super.key,
    required this.payload,
    required this.more,
    required this.onOpen,
    required this.onDismiss,
    required this.onHold,
    this.onMore,
    this.onReview,
    this.send = quickSendForPayload,
  });

  final Map<String, dynamic> payload;

  /// How many more are waiting behind this one.
  final int more;
  final VoidCallback onOpen;
  final VoidCallback onDismiss;
  final ValueChanged<bool> onHold;

  /// Opens the full list from the "+N" count.
  final VoidCallback? onMore;

  /// Opens the vault sheet for a vault approval. Without it the banner opens
  /// the session instead, so a secret is still never released from here.
  final VoidCallback? onReview;
  final Future<bool> Function(Map<String, dynamic>, QuickAction) send;

  @override
  State<PhoneHeadsUp> createState() => _PhoneHeadsUpState();
}

/// The pill's ink: the same near-black plate in light and dark, with light
/// words, as the system draws its own.
const Color kHeadsUpPlate = Color(0xFF000000);
const Color _ink = Color(0xFFF4F2EE);
const Color _ink3 = Color(0xFF9C9891);

class _PhoneHeadsUpState extends State<PhoneHeadsUp> {
  String? _busy;
  double _drag = 0;
  bool _open = false;

  void _expand() {
    if (_open) return;
    HapticFeedback.selectionClick();
    setState(() => _open = true);
    // An open card stays until it is answered or put away.
    widget.onHold(true);
  }

  Future<void> _decide(bool approve) async {
    if (_busy != null) return;
    setState(() => _busy = approve ? 'Approving' : 'Declining');
    widget.onHold(true);
    final ok = await widget.send(
        widget.payload,
        approve
            ? const QuickApprove(via: 'notification')
            : const QuickDeny(via: 'notification'));
    if (!mounted) return;
    if (ok) {
      widget.onHold(false);
      HapticFeedback.lightImpact();
      toast(context, approve ? 'Approved' : 'Declined');
      widget.onDismiss();
    } else {
      widget.onHold(_open);
      setState(() => _busy = null);
      toast(context, 'Could not send. Open it to answer.', danger: true);
    }
  }

  Widget _face(String id, double size, {bool vault = false}) => SizedBox(
        width: size,
        height: size,
        child: Stack(clipBehavior: Clip.none, children: [
          Container(
            width: size,
            height: size,
            decoration: const BoxDecoration(
                color: Color(0xFF2A2826), shape: BoxShape.circle),
            clipBehavior: Clip.antiAlias,
            child: AgentMochi(id, size: size),
          ),
          if (vault)
            const Positioned(right: -3, bottom: -2, child: VaultKeyBadge()),
        ]),
      );

  Widget _more() => Semantics(
        button: true,
        label: 'Show all ${widget.more + 1}',
        excludeSemantics: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onMore,
          // 44 target around the small count.
          child: Container(
            key: const ValueKey('heads-up-more'),
            constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
            alignment: Alignment.center,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                  color: _ink.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(10)),
              child: Text('+${widget.more}',
                  style: sans(12.5, color: _ink, tabular: true)),
            ),
          ),
        ),
      );

  Widget _button(String label,
          {required VoidCallback? onTap,
          bool primary = false,
          bool busy = false,
          Key? key,
          String? semantics}) =>
      Expanded(
        child: Semantics(
          button: true,
          enabled: onTap != null,
          label: semantics ?? label,
          onTap: onTap,
          excludeSemantics: true,
          child: TapDetector(
            key: key,
            behavior: HitTestBehavior.opaque,
            onTap: onTap,
            child: Container(
              height: 44,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                  color: primary ? _ink : _ink.withValues(alpha: 0.13),
                  borderRadius: BorderRadius.circular(22)),
              // Working keeps the label; a spinner sits before it.
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                if (busy) ...[
                  Spinner(size: 13, color: primary ? kHeadsUpPlate : _ink),
                  const SizedBox(width: 8),
                ],
                Flexible(
                  child: Text(label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: sans(15, color: primary ? kHeadsUpPlate : _ink)),
                ),
              ]),
            ),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final p = widget.payload;
    final kind = notificationKind(p);
    final needs = kind == 'waiting';
    final raw = '${p['title'] ?? ''}'.trim();
    final who = notificationShortName(
        raw.isEmpty ? (needs ? 'Snippet' : informationTitle(p)) : raw);
    final body = notificationBody(p).replaceAll(RegExp(r'\s+'), ' ').trim();
    final String? line = body.isNotEmpty
        ? body
        : needs
            ? 'Needs you'
            : (informationTitle(p) == who ? null : informationTitle(p));
    final ago = notificationAgo(p['created_at']);
    final vault = vaultApprovalOf(p);
    final approval = vault == null && cardActionFor(p) == CardAction.approval;
    final String? vaultLine = vault == null ? null : vaultWants(p, vault);
    final agent = '${p['agent_id'] ?? 'snippet'}';
    final review = widget.onReview ?? widget.onOpen;
    // Asks, approvals and vault requests open into a card; updates open the
    // conversation straight away.
    final grows = needs || vault != null;
    final reduced = MediaQuery.maybeDisableAnimationsOf(context) ?? false;

    final Widget pill = Semantics(
      button: true,
      label: (vault != null
              ? ['Vault approval', vaultLine!, ago]
              : [
                  who,
                  needs ? 'needs you' : 'notification',
                  if (line != null) line,
                  ago
                ])
          .join(', '),
      hint: grows ? 'Opens to answer' : null,
      onTap: grows ? _expand : widget.onOpen,
      excludeSemantics: true,
      child: TapDetector(
        key: const ValueKey('heads-up-pill'),
        behavior: HitTestBehavior.opaque,
        onTap: grows ? _expand : widget.onOpen,
        child: Container(
          constraints: const BoxConstraints(minHeight: 44, maxWidth: 340),
          padding: EdgeInsets.fromLTRB(6, 0, widget.more > 0 ? 2 : 14, 0),
          decoration: _plateDecoration(22),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            _face(agent, 32, vault: vault != null),
            const SizedBox(width: 10),
            Flexible(
              child: Text.rich(
                TextSpan(children: [
                  TextSpan(
                      text: vault != null ? 'Vault approval' : who,
                      style: TextStyle(color: vault != null ? MK.amber : _ink)),
                  TextSpan(
                      text: vault != null
                          ? ''
                          : needs
                              ? '  needs you'
                              : (line == null ? '' : '  $line'),
                      style: const TextStyle(color: _ink3)),
                ]),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: sans(14.5, height: 1.2),
              ),
            ),
            if (needs || vault != null) ...[
              const SizedBox(width: 8),
              Container(
                  width: 7,
                  height: 7,
                  decoration:
                      BoxDecoration(color: MK.amber, shape: BoxShape.circle)),
            ],
            if (widget.more > 0) _more(),
          ]),
        ),
      ),
    );

    Widget card() {
      final headline = vault != null ? vaultLine! : (line ?? who);
      return Container(
        key: const ValueKey('heads-up-card'),
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
        decoration: _plateDecoration(30),
        child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Semantics(
                button: true,
                label: 'Open',
                child: TapDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _busy == null
                      ? (vault != null ? review : widget.onOpen)
                      : null,
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(children: [
                          _face(agent, 34, vault: vault != null),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(vault != null ? 'Vault approval' : who,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: sans(15,
                                    color: vault != null ? MK.amber : _ink)),
                          ),
                          if (widget.more > 0) _more(),
                          if (ago.isNotEmpty) ...[
                            const SizedBox(width: 6),
                            Text(ago,
                                style: sans(13, color: _ink3, tabular: true)),
                          ],
                        ]),
                        const SizedBox(height: 10),
                        Text(headline,
                            maxLines: 6,
                            overflow: TextOverflow.ellipsis,
                            style: sans(16, height: 1.35, color: _ink)),
                      ]),
                ),
              ),
              const SizedBox(height: 14),
              Row(children: [
                if (approval) ...[
                  _button('Not yet', busy: _busy == 'Declining',
                      onTap: _busy == null ? () => _decide(false) : null),
                  const SizedBox(width: 8),
                  _button('Go ahead', busy: _busy == 'Approving',
                      primary: true,
                      onTap: _busy == null ? () => _decide(true) : null),
                ] else ...[
                  _button('Later', onTap: widget.onDismiss),
                  const SizedBox(width: 8),
                  _button(vault != null ? 'Review' : 'Answer',
                      key: vault != null
                          ? const ValueKey('heads-up-review')
                          : null,
                      primary: true,
                      semantics:
                          vault != null ? 'Review vault request' : null,
                      onTap: vault != null ? review : widget.onOpen),
                ],
              ]),
            ]),
      );
    }

    final shown = AnimatedSize(
      duration: reduced ? Duration.zero : Motion.open,
      curve: Motion.enter,
      alignment: Alignment.topCenter,
      child: _open ? card() : Center(child: pill),
    );

    // Up flicks it away; sideways is the Dismissible.
    return Semantics(
      container: true,
      onDismiss: widget.onDismiss,
      customSemanticsActions: {
        const CustomSemanticsAction(label: 'Dismiss'): widget.onDismiss,
      },
      child: GestureDetector(
        onVerticalDragUpdate: (d) =>
            setState(() => _drag = (_drag + d.delta.dy).clamp(-120.0, 0.0)),
        onVerticalDragEnd: (d) {
          if (_drag < -28 || d.velocity.pixelsPerSecond.dy < -400) {
            HapticFeedback.selectionClick();
            widget.onDismiss();
          } else {
            setState(() => _drag = 0);
          }
        },
        child: Transform.translate(
          offset: Offset(0, _drag),
          child: Opacity(
            opacity: (1 + _drag / 120).clamp(0.0, 1.0),
            child: Dismissible(
              key: ObjectKey(widget.payload),
              direction: DismissDirection.horizontal,
              // Nothing below to close up, and the pill may still be sizing.
              resizeDuration: null,
              onDismissed: (_) => widget.onDismiss(),
              // Its own text ground: the overlay sits above any Material.
              child: Material(type: MaterialType.transparency, child: shown),
            ),
          ),
        ),
      ),
    );
  }
}

/// The pill and its card: near black in both themes; on dark a faint light
/// edge keeps it off the page, with no shadow.
BoxDecoration _plateDecoration(double radius) => BoxDecoration(
      color: kHeadsUpPlate,
      borderRadius: BorderRadius.circular(radius),
      border: Border.all(color: _ink.withValues(alpha: 0.12)),
    );
