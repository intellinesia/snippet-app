import 'dart:async';

import 'package:flutter/material.dart';

import '../api.dart';
import '../desk/wakes/desktop_wakes.dart';
import '../models.dart';
import '../mobile_kit.dart';
import '../plain_error.dart';
import '../platform.dart';
import '../settings_form.dart';
import '../theme.dart';
import '../wake_feed.dart';
import '../wake_models.dart';
import '../widgets.dart';
import 'agent_wake_panel.dart';
import 'wake_rows.dart';

/// Every wake on this machine in one list: one-offs, recurring wakes and
/// watches, for agents, Lead and sessions alike.
class WakesScreen extends StatefulWidget {
  const WakesScreen({
    super.key,
    required this.client,
    this.embedded = false,
    this.onBack,
  });

  final DaemonClient client;
  final bool embedded;

  /// Phone drill-down back action; the screen then draws its own header.
  final VoidCallback? onBack;

  @override
  State<WakesScreen> createState() => WakesScreenState();
}

class WakesScreenState extends State<WakesScreen> {
  final _desk = GlobalKey<DesktopWakesState>();
  WakeFeed? _live;
  WakeFeed get _feed => _live ??= WakeFeed(widget.client);

  @override
  void dispose() {
    _live?.dispose();
    super.dispose();
  }

  void _open(BuildContext ctx, String owner, String name,
      {String? wakeName, bool create = false}) {
    showAgentWakeSettings(ctx,
        client: widget.client,
        owner: owner,
        name: name,
        point: lastPointerDown,
        wakeName: wakeName,
        create: create,
        onChanged: _feed.refresh);
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    if (!kMobile) return DesktopWakes(key: _desk, client: widget.client);
    return ListenableBuilder(
        listenable: _feed, builder: (context, _) => _phone(context));
  }

  Widget _phone(BuildContext context) {
    final agents = _feed.agents;
    final child = CardGroupScope(child: _phoneBody(context));
    if (widget.onBack == null) return child;
    final page = MkPage(
      title: 'Wakes',
      onBack: widget.onBack,
      actions: [
        if (!kAndroidLook && agents != null)
          MkAction('plus', 'New wake', () => _newWake(context, agents)),
      ],
      bottomClearance: false,
      slivers: [
        SliverFillRemaining(hasScrollBody: true, child: child),
      ],
    );
    if (!kAndroidLook || agents == null) return page;
    return Stack(children: [
      page,
      Positioned(
        right: 16,
        bottom: 16 + MediaQuery.paddingOf(context).bottom,
        child: Builder(
          builder: (ctx) => GestureDetector(
            key: const Key('wake-new-fab'),
            onTap: () => _newWake(ctx, agents),
            child: Container(
              width: MK.androidFab,
              height: MK.androidFab,
              decoration: BoxDecoration(
                color: AppColors.fg1,
                borderRadius: BorderRadius.circular(16),
                boxShadow: const [
                  BoxShadow(
                      color: Color(0x66000000),
                      blurRadius: 18,
                      offset: Offset(0, 6)),
                ],
              ),
              child: Center(
                child: AppIcon('plus', size: 24, color: AppColors.pageBg),
              ),
            ),
          ),
        ),
      ),
    ]);
  }

  Widget _phoneBody(BuildContext context) {
    final agents = _feed.agents;
    if (_feed.error != null) {
      return ListView(padding: const EdgeInsets.only(bottom: 24), children: [
        SettingsGroup(children: [
          SettingsRow(
            label: "Couldn't load wakes",
            sub: shownError(thrownText(_feed.error!)),
            danger: true,
            trailing: Btn('Retry', small: true, onTap: _feed.refresh),
          ),
        ]),
      ]);
    }
    if (_feed.book == null || agents == null) return const ListSkeleton();
    final entries = _feed.entries;
    if (entries.isEmpty) {
      return EmptyState(
        icon: 'calendar-clock',
        title: 'Nothing wakes on its own yet',
        body:
            'Wake an agent once, every so often, or when something it watches changes.',
        action: Btn('New wake', onTap: () => _newWake(context, agents)),
      );
    }
    final now = wakeClock();
    final actions = WakeRowActions(
      open: (ctx, e) =>
          _open(ctx, e.owner, _feed.ownerName(e.owner), wakeName: e.wakeName),
      toggle: (e, on) => unawaited(_run(() => _feed.setEnabled(e.id, on))),
      cancel: (e) => unawaited(_run(() => _feed.cancel(e))),
    );
    final byOwner = <String, List<WakeEntry>>{};
    for (final e in entries) {
      byOwner.putIfAbsent(e.owner, () => []).add(e);
    }
    // Same order as WakeEntry.list: live wakes by next fire, then
    // paused, then ones that went; watches interleave with wakes.
    int rank(WakeEntry e) => e.status.live
        ? 0
        : e.status == WakeStatus.paused
            ? 1
            : 2;
    int compareRows(WakeEntry x, WakeEntry y) {
      final r = rank(x).compareTo(rank(y));
      if (r != 0) return r;
      final an = x.nextAt, bn = y.nextAt;
      if (an != null && bn != null) return an.compareTo(bn);
      if (an != null) return -1;
      if (bn != null) return 1;
      return x.title.toLowerCase().compareTo(y.title.toLowerCase());
    }

    for (final rows in byOwner.values) {
      rows.sort(compareRows);
    }
    final owners = byOwner.keys.toList()
      ..sort((a, b) {
        final aa = byOwner[a]!.first;
        final bb = byOwner[b]!.first;
        return compareRows(aa, bb);
      });
    return ListView(padding: const EdgeInsets.only(bottom: 24), children: [
      for (final owner in owners) ...[
        WakeOwnerSection(_feed.ownerName(owner), byOwner[owner]!.first),
        MkList(children: [
          for (final e in byOwner[owner]!)
            WakePhoneRow(
                entry: e,
                ownerName: _feed.ownerName(e.owner),
                actions: actions,
                now: now),
        ]),
      ],
    ]);
  }

  /// Starts the owner picker for a new wake when the machine list is loaded.
  void createWake() {
    // Desktop: the Wakes page's own dialog.
    if (!kMobile) return _desk.currentState?.newWake();
    final agents = _feed.agents;
    if (agents != null) _newWake(context, agents);
  }

  Future<void> _run(Future<void> Function() change) async {
    try {
      await change();
    } catch (e) {
      if (mounted) toast(context, thrownText(e), danger: true);
    }
  }

  /// A new wake starts from its owner: an agent or Lead is picked, then the
  /// owner's wake editor opens ready to fill in.
  Future<void> _newWake(
      BuildContext ctx, List<CoordinationAgent> agents) async {
    final picked = await showAppMenu<String>(ctx, anchor: ctx, items: [
      appMenuHeading<String>('Wake who?'),
      appMenuItem(value: 'lead', label: 'Lead', icon: 'sparkles'),
      for (final a in agents)
        appMenuItem(value: a.id, label: a.humanName, icon: 'agent'),
    ]);
    if (!mounted || picked == null) return;
    // ignore: use_build_context_synchronously
    _open(ctx, picked, _feed.ownerName(picked), create: true);
  }
}
