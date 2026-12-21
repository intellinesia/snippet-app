import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';

import 'mobile_kit.dart' show MK, showMkSheet;
import 'notification_banner.dart' show notificationShortName;
import 'notification_card.dart' show CardAction, cardActionFor;
import 'notification_text.dart';
import 'session_quick_send.dart';
import 'theme.dart';
import 'toast.dart';
import 'components.dart' show Spinner;
import 'tap_detector.dart';
import 'widgets.dart' show AppIcon;

/// A phone approval that asks for vault secrets, or null for any other card.
ApprovalSummary? vaultApprovalOf(Map<String, dynamic> payload) {
  if (cardActionFor(payload) != CardAction.approval) return null;
  final approval = approvalOf(payload['attention']);
  return approval != null && approval.secrets.isNotEmpty ? approval : null;
}

/// The session the request comes from, as the heads-up and sheet name it.
String vaultSessionName(Map<String, dynamic> payload) {
  final raw = '${payload['title'] ?? ''}'.trim();
  return raw.isEmpty ? 'A session' : notificationShortName(raw);
}

String vaultWants(Map<String, dynamic> payload, ApprovalSummary a) {
  final n = a.secrets.length;
  return '${vaultSessionName(payload)} wants $n ${n == 1 ? 'secret' : 'secrets'}';
}

/// "A", "A and B", "A, B and C".
String joinNames(List<String> names) => names.length < 2
    ? names.join()
    : '${names.sublist(0, names.length - 1).join(', ')} and ${names.last}';

enum VaultDecision { allowed, denied }

/// Opens the focused vault sheet. Nothing is sent until Allow once or Deny;
/// closing the sheet any other way leaves the request waiting.
Future<VaultDecision?> showVaultApprovalSheet(
  BuildContext context, {
  required Map<String, dynamic> payload,
  required ApprovalSummary approval,
  Future<bool> Function(Map<String, dynamic>, QuickAction) send =
      quickSendForPayload,
  VoidCallback? onOpenSession,
  Duration autoClose = const Duration(seconds: 2),
}) async {
  VaultDecision? decided;
  final sending = ValueNotifier(false);
  await showMkSheet<void>(
    context,
    dragLocked: sending,
    builder: (_) => VaultApprovalSheet(
      sending: sending,
      payload: payload,
      approval: approval,
      send: send,
      onOpenSession: onOpenSession,
      autoClose: autoClose,
      onDecided: (d) => decided = d,
    ),
  );
  sending.dispose();
  return decided;
}

enum _Phase { waiting, allowing, denying, allowed, denied }

class VaultApprovalSheet extends StatefulWidget {
  const VaultApprovalSheet({
    super.key,
    required this.payload,
    required this.approval,
    required this.send,
    required this.onDecided,
    this.onOpenSession,
    this.autoClose = const Duration(seconds: 2),
    this.sending,
  });

  /// Raised while an answer is in flight; the sheet host locks its swipe-down.
  final ValueNotifier<bool>? sending;

  final Map<String, dynamic> payload;
  final ApprovalSummary approval;
  final Future<bool> Function(Map<String, dynamic>, QuickAction) send;
  final ValueChanged<VaultDecision> onDecided;
  final VoidCallback? onOpenSession;
  final Duration autoClose;

  @override
  State<VaultApprovalSheet> createState() => _VaultApprovalSheetState();
}

class _VaultApprovalSheetState extends State<VaultApprovalSheet> {
  var _phase = _Phase.waiting;
  var _failed = false;
  Timer? _close;

  ApprovalSummary get _a => widget.approval;
  String get _tool =>
      '${(widget.payload['attention'] as Map?)?['tool'] ?? ''}'.trim();

  /// A screen reader user needs time to hear and act on the result, so the
  /// sheet only closes itself when none is running.
  bool get _autoCloses =>
      widget.autoClose > Duration.zero &&
      !MediaQuery.accessibleNavigationOf(context);

  /// Large text takes longer to read, so the confirmation stays twice as long.
  Duration get _dwell => MediaQuery.textScalerOf(context).scale(14) > 14 * 1.3
      ? widget.autoClose * 2
      : widget.autoClose;

  @override
  void dispose() {
    _close?.cancel();
    super.dispose();
  }

  Future<void> _decide(bool allow) async {
    if (_phase != _Phase.waiting) return;
    setState(() {
      _phase = allow ? _Phase.allowing : _Phase.denying;
      _failed = false;
    });
    widget.sending?.value = true;
    final ok = await widget.send(
        widget.payload,
        allow
            ? const QuickApprove(via: 'notification')
            : const QuickDeny(via: 'notification'));
    if (!mounted) return;
    widget.sending?.value = false;
    if (!ok) {
      setState(() {
        _phase = _Phase.waiting;
        _failed = true;
      });
      return;
    }
    HapticFeedback.lightImpact();
    widget.onDecided(allow ? VaultDecision.allowed : VaultDecision.denied);
    setState(() => _phase = allow ? _Phase.allowed : _Phase.denied);
    final title = allow ? 'Allowed once' : 'Denied';
    final view = View.maybeOf(context);
    if (view != null) {
      SemanticsService.sendAnnouncement(view, title, TextDirection.ltr);
    }
    if (_autoCloses) {
      _close = Timer(_dwell, () {
        if (mounted) Navigator.of(context).maybePop();
      });
    }
  }

  void _openSession() {
    _close?.cancel();
    Navigator.of(context).maybePop();
    widget.onOpenSession?.call();
  }

  @override
  Widget build(BuildContext context) {
    final resolved = _phase == _Phase.allowed || _phase == _Phase.denied;
    final reduce = MediaQuery.disableAnimationsOf(context);
    final busy = _phase == _Phase.allowing || _phase == _Phase.denying;
    // An answer in flight cannot be swiped away; a close before answering says
    // plainly that nothing was sent.
    return PopScope(
      canPop: !busy,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop && _phase == _Phase.waiting) {
          toast(context, 'Not answered. Nothing was released.');
        }
      },
      child: AnimatedSwitcher(
        duration: reduce ? Duration.zero : const Duration(milliseconds: 220),
        switchInCurve: Curves.easeOutCubic,
        layoutBuilder: (current, previous) => Stack(
            alignment: Alignment.bottomCenter,
            children: [...previous, if (current != null) current]),
        child: resolved
            ? KeyedSubtree(key: ValueKey(_phase), child: _resolved())
            : KeyedSubtree(
                key: const ValueKey('waiting'), child: _waiting(context)),
      ),
    );
  }

  Widget _waiting(BuildContext context) {
    final busy = _phase != _Phase.waiting;
    final lane = _a.lane;
    final tool = _tool;
    final reason = (widget.payload['attention'] as Map?)?['reason'];
    final details = [
      if (lane != null) ('Lane', lane),
      if (tool.isNotEmpty) ('Tool', tool),
    ];
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Flexible(
          child: SingleChildScrollView(
            key: const ValueKey('vault-sheet-scroll'),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(children: [
                  const _KeyDisc(size: 28),
                  const SizedBox(width: 10),
                  Flexible(
                    child: Text('Vault approval',
                        style:
                            sans(13.5, weight: W.label, color: AppColors.run)),
                  ),
                ]),
                const SizedBox(height: 12),
                Semantics(
                  header: true,
                  child: Text(vaultWants(widget.payload, _a),
                      style: sans(19,
                          weight: W.title, height: 1.35, color: AppColors.fg1)),
                ),
                const SizedBox(height: 16),
                _SecretList(names: _a.secrets),
                if (reason is String && reason.trim().isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text(reason.trim(), style: sans(14, height: 1.45, color: AppColors.fg1)),
                ],
                if (details.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  for (final (label, value) in details)
                    _Detail(label: label, value: value),
                ],
                if (_a.command.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text('Command', style: sans(13, color: AppColors.fg3)),
                  const SizedBox(height: 8),
                  _CommandWell(command: _a.command),
                ],
                const SizedBox(height: 10),
                Text(
                    'Values are injected for this call only and redacted '
                    'from output.',
                    style: sans(12.5, height: 1.45, color: AppColors.fg3)),
                const SizedBox(height: 16),
              ],
            ),
          ),
        ),
        if (_failed)
          Padding(
            padding: const EdgeInsets.only(top: 4, bottom: 12),
            child: Semantics(
              liveRegion: true,
              child: Text(
                  widget.onOpenSession != null
                      ? 'Could not send. Nothing was released. Try again, or '
                          'open the session to answer there.'
                      : 'Could not send. Nothing was released. Try again.',
                  key: const ValueKey('vault-send-failed'),
                  style: sans(13, height: 1.4, color: AppColors.danger)),
            ),
          ),
        _SheetButton(
          key: const ValueKey('vault-allow'),
          label: 'Allow once',
          semantics: 'Allow once: release ${joinNames(_a.secrets)} to this '
              'command',
          primary: true,
          busy: _phase == _Phase.allowing,
          onTap: busy ? null : () => _decide(true),
        ),
        const SizedBox(height: 8),
        _SheetButton(
          key: const ValueKey('vault-deny'),
          label: 'Deny',
          semantics: 'Deny: release nothing',
          busy: _phase == _Phase.denying,
          onTap: busy ? null : () => _decide(false),
        ),
        // The recovery route the failure line names.
        if (_failed && widget.onOpenSession != null) ...[
          const SizedBox(height: 8),
          _SheetButton(
            key: const ValueKey('vault-failed-open-session'),
            label: 'Open session',
            quiet: true,
            onTap: busy ? null : _openSession,
          ),
        ],
      ],
    );
  }

  Widget _resolved() {
    final allowed = _phase == _Phase.allowed;
    final names = joinNames(_a.secrets);
    final where = _a.lane != null
        ? 'in lane ${_a.lane}'
        : 'in ${vaultSessionName(widget.payload)}';
    final status = allowed ? 'Running $where' : 'The command will not run';
    final closes = _autoCloses
        ? ' · closes in ${(_dwell.inMilliseconds / 1000).round()} s'
        : '';
    final monoStyle = mono(13, height: 1.5, color: AppColors.fg2);
    final textStyle = sans(14, height: 1.5, color: AppColors.fg2);
    return Column(
      key: const ValueKey('vault-resolved'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 8),
        Center(
          child: Container(
            width: 56,
            height: 56,
            decoration: BoxDecoration(
                color: AppColors.surface3, shape: BoxShape.circle),
            alignment: Alignment.center,
            child: AppIcon(allowed ? 'check' : 'x',
                size: 22, color: AppColors.fg1),
          ),
        ),
        const SizedBox(height: 16),
        Semantics(
          liveRegion: true,
          header: true,
          child: Text(allowed ? 'Allowed once' : 'Denied',
              textAlign: TextAlign.center,
              style: sans(20, weight: W.title, color: AppColors.fg1)),
        ),
        const SizedBox(height: 8),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: allowed
              ? Text.rich(
                  TextSpan(children: [
                    for (final (i, n) in _a.secrets.indexed) ...[
                      if (i > 0)
                        TextSpan(
                            text: i == _a.secrets.length - 1 ? ' and ' : ', ',
                            style: textStyle),
                      TextSpan(text: n, style: monoStyle),
                    ],
                    TextSpan(
                        text: _a.secrets.length == 1
                            ? ' was released to this command only.'
                            : ' were released to this command only.',
                        style: textStyle),
                  ]),
                  key: const ValueKey('vault-released'),
                  semanticsLabel: '$names '
                      '${_a.secrets.length == 1 ? 'was' : 'were'} released to '
                      'this command only.',
                  textAlign: TextAlign.center,
                )
              : Text('No secrets were released.',
                  textAlign: TextAlign.center, style: textStyle),
        ),
        const SizedBox(height: 8),
        Text('$status$closes',
            textAlign: TextAlign.center,
            style: sans(13, height: 1.4, color: AppColors.fg3)),
        const SizedBox(height: 24),
        if (widget.onOpenSession != null)
          _SheetButton(
            key: const ValueKey('vault-open-session'),
            label: 'Open session',
            onTap: _openSession,
          ),
        if (!_autoCloses) ...[
          const SizedBox(height: 8),
          _SheetButton(
            key: const ValueKey('vault-done'),
            label: 'Done',
            quiet: true,
            onTap: () => Navigator.of(context).maybePop(),
          ),
        ],
      ],
    );
  }
}

/// The amber key on a tinted disc: the vault's mark on the banner and sheet.
class _KeyDisc extends StatelessWidget {
  const _KeyDisc({required this.size});
  final double size;

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
            color: AppColors.run.withValues(alpha: 0.16),
            shape: BoxShape.circle),
        alignment: Alignment.center,
        child: AppIcon('key', size: size * 0.5, color: AppColors.run),
      );
}

class VaultKeyBadge extends StatelessWidget {
  const VaultKeyBadge({super.key});

  @override
  Widget build(BuildContext context) => Container(
        width: 18,
        height: 18,
        decoration: BoxDecoration(
          color: AppColors.run,
          shape: BoxShape.circle,
          border: Border.all(color: AppColors.surface2, width: 2),
        ),
        alignment: Alignment.center,
        child: AppIcon('key', size: 9, color: MK.onPrimary),
      );
}

class _SecretList extends StatelessWidget {
  const _SecretList({required this.names});
  final List<String> names;

  @override
  Widget build(BuildContext context) {
    // Large text puts "this call" under the name so the name never breaks.
    final stacked = MediaQuery.textScalerOf(context).scale(14) > 14 * 1.3;
    final tag = Text('this call', style: sans(12.5, color: AppColors.fg3));
    return Container(
      decoration: BoxDecoration(
          color: AppColors.surface2, borderRadius: BorderRadius.circular(16)),
      padding: const EdgeInsets.symmetric(horizontal: 14),
      child: Column(children: [
        for (final (i, name) in names.indexed) ...[
          if (i > 0) Container(height: 1, color: MK.hairline),
          Semantics(
            label: 'Secret $name, this call only',
            excludeSemantics: true,
            child: ConstrainedBox(
              key: ValueKey('vault-secret-$name'),
              constraints: const BoxConstraints(minHeight: 48),
              child: Row(children: [
                AppIcon('lock', size: 14, color: AppColors.fg3),
                const SizedBox(width: 12),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(name,
                              style: mono(13.5,
                                  height: 1.35, color: AppColors.fg1)),
                          if (stacked) tag,
                        ]),
                  ),
                ),
                if (!stacked) ...[const SizedBox(width: 12), tag],
              ]),
            ),
          ),
        ],
      ]),
    );
  }
}

class _Detail extends StatelessWidget {
  const _Detail({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Semantics(
        label: '$label $value',
        excludeSemantics: true,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 36),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 6),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(label, style: sans(14, color: AppColors.fg3)),
              const SizedBox(width: 16),
              Expanded(
                child: Text(value,
                    textAlign: TextAlign.end,
                    style: sans(14, color: AppColors.fg1)),
              ),
            ]),
          ),
        ),
      );
}

/// The whole command, wrapped rather than cut, so nothing hides off the edge.
class _CommandWell extends StatelessWidget {
  const _CommandWell({required this.command});
  final String command;

  @override
  Widget build(BuildContext context) => Semantics(
        label: 'Command: $command',
        excludeSemantics: true,
        child: Container(
          key: const ValueKey('vault-command'),
          decoration: BoxDecoration(
              color: AppColors.surface1,
              borderRadius: BorderRadius.circular(12)),
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          child: Text(command,
              softWrap: true,
              style: mono(12.5, height: 1.55, color: AppColors.fg2)),
        ),
      );
}

/// Full width, 52 high: the sheet's thumb-zone actions.
class _SheetButton extends StatelessWidget {
  const _SheetButton({
    super.key,
    required this.label,
    this.semantics,
    this.onTap,
    this.primary = false,
    this.quiet = false,
    this.busy = false,
  });
  final String label;
  final String? semantics;
  final VoidCallback? onTap;
  final bool primary;
  final bool quiet;
  final bool busy;

  // Kit control height: a pill inside the 48 touch target.
  static const double height = 44;

  @override
  Widget build(BuildContext context) {
    final fg = primary ? MK.onPrimary : AppColors.fg1;
    final bg = primary
        ? AppColors.fg1
        : quiet
            ? Colors.transparent
            : AppColors.surface3;
    return Semantics(
      container: true,
      button: true,
      enabled: onTap != null,
      onTap: onTap,
      label: semantics ?? label,
      excludeSemantics: true,
      child: TapDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: height),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            decoration: BoxDecoration(
              color: onTap == null && !busy ? bg.withValues(alpha: 0.5) : bg,
              borderRadius: BorderRadius.circular(height / 2),
            ),
            alignment: Alignment.center,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (busy) ...[
                  Spinner(size: 14, color: fg),
                  const SizedBox(width: 10),
                ],
                Flexible(
                  child: Text(label,
                      textAlign: TextAlign.center,
                      style:
                          sans(15, weight: W.label, height: 1.3, color: fg)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
