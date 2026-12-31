import 'dart:async';

import 'package:flutter/material.dart';

import '../mobile_kit/chrome.dart' show MkSheetPage, mkBackButton;
import '../mobile_kit/tokens.dart' show mkTileFill;

import '../api.dart';
import '../swr.dart';
import '../desk_tokens.dart';
import '../theme.dart';
import '../widgets.dart';
import '../pull_refresh.dart';
import '../platform.dart';
import '../tap_detector.dart';
import '../plain_error.dart';

/// Asks, then stops a background job. Says so when the stop fails.
Future<bool> confirmStopJob(BuildContext context, DaemonClient client,
        {required String session,
        required String id,
        required String name,
        VoidCallback? onStopping,
        VoidCallback? onFailed}) =>
    _confirmStop(context, 'job', name, () {
      onStopping?.call();
      return client.bgKill(session, id);
    }, onFailed: onFailed);

/// Desktop jobs asked to stop, until the machine says they have. Every list
/// of them reads the same answer.
class JobStops extends ChangeNotifier {
  JobStops._();
  static final instance = JobStops._();

  final _ids = <String>{};

  bool has(String session, Object? id) => _ids.contains('$session|$id');

  /// Asks, stops, and waits for the job to be gone. [refresh] reloads the
  /// caller's list before the job stops being shown as stopping.
  Future<void> stop(BuildContext context, DaemonClient client,
      {required String session,
      required String id,
      required String name,
      required Future<void> Function() refresh}) async {
    final key = '$session|$id';
    if (_ids.contains(key)) return;
    var failed = false;
    final asked = await confirmStopJob(context, client,
        session: session, id: id, name: name, onStopping: () {
      _ids.add(key);
      notifyListeners();
    }, onFailed: () => failed = true);
    if (!asked) return;
    final gone = !failed && await _gone(client, session, id);
    try {
      await refresh();
    } catch (_) {}
    _ids.remove(key);
    notifyListeners();
    if (!failed && !gone && context.mounted) {
      toast(context, "Couldn't confirm the job stopped. Try again.",
          danger: true);
    }
  }

  static Future<bool> _gone(
      DaemonClient client, String session, String id) async {
    for (final wait in const [0, 500, 1000, 2000, 3000, 4000, 5000]) {
      await Future<void>.delayed(Duration(milliseconds: wait));
      try {
        final jobs =
            await client.bgList(session).timeout(const Duration(seconds: 5));
        if (!jobs.any((p) => '${p['id']}' == id && p['running'] == true)) {
          return true;
        }
      } catch (_) {}
    }
    return false;
  }
}

/// Asks, then stops a lane. Says so when the stop fails.
Future<bool> confirmStopLane(BuildContext context, DaemonClient client,
        {required String session, required String id, required String name}) =>
    _confirmStop(context, 'lane', name, () => client.cancelLane(session, id));

Future<bool> _confirmStop(BuildContext context, String kind, String name,
    Future<void> Function() stop,
    {VoidCallback? onFailed}) async {
  final line = name.replaceAll(RegExp(r'\s+'), ' ').trim();
  final ok = await confirmAction(context,
      title: 'Stop this $kind?',
      body: line.length > 120 ? '${line.substring(0, 120)}…' : line,
      confirmLabel: 'Stop',
      danger: true);
  if (!ok) return false;
  try {
    await stop();
  } catch (_) {
    onFailed?.call();
    if (context.mounted) {
      toast(context, "Couldn't stop the $kind. Try again.", danger: true);
    }
  }
  return true;
}

/// Background processes the agent started (dev servers, tunnels, a browser) via
/// `bash {background:true}`. Lists them from /bg with a live status, a log tail,
/// and a stop button. Revalidates when the daemon reports a process change.
class ProcessesScreen extends StatefulWidget {
  final DaemonClient client;
  final String sessionId;
  final VoidCallback? onClose;

  /// Renders only the list (no scaffold or header) for the Activity panel.
  final bool embedded;
  const ProcessesScreen(
      {super.key,
      required this.client,
      required this.sessionId,
      this.onClose,
      this.embedded = false});
  @override
  State<ProcessesScreen> createState() => _ProcessesScreenState();
}

class _ProcessesScreenState extends State<ProcessesScreen> {
  List<Map<String, dynamic>>? _procs;
  bool _loading = true;
  String? _error;
  String? _openLogId;
  String _log = '';
  bool _logLoading = false;
  bool _logFailed = false;
  late final Swr<List<Map<String, dynamic>>> _list;

  @override
  void initState() {
    super.initState();
    _list = Swr<List<Map<String, dynamic>>>(
      client: widget.client,
      key: 'bg:${widget.sessionId}',
      fetch: () => widget.client.bgList(widget.sessionId),
      revalidateOn: (e) => e['kind'] == 'process',
      onChange: _sync,
    );
    if (!kMobile) JobStops.instance.addListener(_sync);
    _procs = _list.data;
    _loading = _procs == null;
  }

  @override
  void dispose() {
    JobStops.instance.removeListener(_sync);
    _list.dispose();
    super.dispose();
  }

  Future<void> _load({bool silent = false}) => _list.refresh();

  void _sync() {
    if (!mounted) return;
    final p = _list.data;
    setState(() {
      _procs = p ?? _procs;
      _loading = _list.loading;
      _error = p == null && _list.error != null ? thrownText(_list.error!) : null;
      if (p != null &&
          _openLogId != null &&
          !p.any((e) => '${e['id']}' == _openLogId)) {
        _openLogId = null;
      }
    });
  }

  final Set<String> _stopping = {};

  Future<void> _kill(String id, String name) async {
    if (!kMobile) {
      return JobStops.instance.stop(context, widget.client,
          session: widget.sessionId, id: id, name: name, refresh: _load);
    }
    final asked = await confirmStopJob(context, widget.client,
        session: widget.sessionId, id: id, name: name, onStopping: () {
      if (mounted) setState(() => _stopping.add(id));
    });
    if (!asked || !mounted) return;
    await _load(silent: true);
    if (mounted) setState(() => _stopping.remove(id));
  }

  Future<void> _toggleLog(String id) async {
    if (_openLogId == id) {
      setState(() {
        _openLogId = null;
        _log = '';
      });
      return;
    }
    setState(() {
      _openLogId = id;
      _log = '';
    });
    await _loadLog(id);
  }

  Future<void> _loadLog(String id) async {
    setState(() {
      _logLoading = true;
      _logFailed = false;
    });
    try {
      final t = await widget.client.bgLog(widget.sessionId, id);
      if (mounted && _openLogId == id) {
        setState(() {
          _log = t;
          _logLoading = false;
        });
      }
    } catch (e) {
      if (mounted && _openLogId == id) {
        setState(() {
          if (kMobile) {
            _log = shownError(thrownText(e));
          } else {
            _logFailed = true;
          }
          _logLoading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // Rebuild on theme change
    final procs = _procs ?? const [];
    if (widget.embedded) {
      Widget note(String t, {bool danger = false}) => Padding(
          padding: EdgeInsets.symmetric(vertical: S.s8),
          child: Text(t,
              style:
                  sans(13, color: danger ? AppColors.danger : AppColors.fg3)));
      if (_loading) return const DeskListSkeleton(faces: false);
      if (_error != null) return note(shownError(_error!), danger: true);
      if (procs.isEmpty) return note('No background processes');
      return _card(procs);
    }
    final column = Column(children: [
          if (!kMobile)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 12, 8),
              child: Row(children: [
                Text('Processes',
                    style: sans(kMobile ? 20 : 16,
                        weight: FontWeight.w500, color: AppColors.fg1)),
                const SizedBox(width: 8),
                if (procs.isNotEmpty)
                  Text('${procs.length}',
                      style: mono(11, color: AppColors.fg3)),
                const Spacer(),
                IconBtn('x',
                    size: 28,
                    iconSize: 14,
                    tooltip: 'Close',
                    onTap: widget.onClose ?? () => Navigator.pop(context)),
              ]),
            ),
          if (_loading)
            const Expanded(child: Center(child: DelayedSpinner()))
          else if (_error != null)
            Expanded(
                child: EmptyState(
                    icon: 'alert-triangle',
                    title: "Couldn't load",
                    body: _error!))
          else if (procs.isEmpty)
            const Expanded(
                child: EmptyState(
                    icon: 'processes',
                    title: 'No background processes',
                    body:
                        'Long-running jobs the agent starts (servers, tunnels) show up here.'))
          else
            Expanded(
                child: PullToRefresh(
                    onRefresh: () => _load(),
                    child: ListView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        // Phone: the rows sit on the sheet as Settings'
                        // do, 12 in from its sides.
                        padding: kMobile
                            ? const EdgeInsets.fromLTRB(12, 12, 12, 32)
                            : EdgeInsets.all(S.s16),
                        children: [
                          _card(procs),
                        ]))),
        ]);
    // Phone: the Settings shell.
    if (kMobile) {
      return Scaffold(
        backgroundColor: AppColors.bg,
        body: MkSheetPage(
          title: 'Processes',
          leading:
              mkBackButton(widget.onClose ?? () => Navigator.maybePop(context)),
          child: column,
        ),
      );
    }
    return Scaffold(
      body: SafeArea(bottom: false, child: column),
    );
  }

  Widget _card(List<Map<String, dynamic>> procs) => Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: kMobile ? mkTileFill(context) : AppColors.surface1,
          borderRadius: BorderRadius.circular(kMobile ? 18 : R.lg),
        ),
        child: Column(children: [
          for (var i = 0; i < procs.length; i++) ...[
            if (i > 0) Divider(height: 1, thickness: 1, color: AppColors.line),
            _row(procs[i]),
          ],
        ]),
      );

  Widget _row(Map<String, dynamic> p) {
    final id = '${p['id'] ?? ''}';
    final cmd = '${p['command'] ?? ''}'.replaceAll('\n', ' ');
    final pid = p['pid'] ?? 0;
    final stopping = !kMobile &&
        p['running'] == true &&
        JobStops.instance.has(widget.sessionId, p['id']);
    final running = p['running'] == true &&
        !stopping &&
        !_stopping.contains('${p['id']}');
    final status = p['status'] as String?;
    final failed = !running && !stopping && status != null && status != '0';
    final statusLabel = stopping
        ? 'Stopping'
        : running
        ? 'running'
        : switch (status) {
            '0' => 'exited (ok)',
            'signal' => 'killed',
            final c? when c.isNotEmpty => 'exited ($c)',
            _ => 'exited',
          };
    final open = _openLogId == id;
    final dotFg = running
        ? toneColors(Tone.ok).$1
        : failed
            ? AppColors.danger
            : AppColors.fg3;
    return Padding(
      padding: EdgeInsets.fromLTRB(S.s12, S.s8, S.s12, S.s8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(color: dotFg, shape: BoxShape.circle)),
          SizedBox(width: S.s8),
          Expanded(
            child: Text(cmd,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: kMobile
                    ? TS.code(AppColors.fg1)
                    : mono(12.5, color: AppColors.fg1)),
          ),
          if (!kMobile) ...[
            _ChipBtn(open ? 'Hide log' : 'Log', () => _toggleLog(id)),
            if (running) ...[
              SizedBox(width: S.s6),
              _ChipBtn('Stop', () => _kill(id, cmd), danger: true),
            ],
          ],
        ]),
        SizedBox(height: kMobile ? S.s6 : 0),
        Row(children: [
          if (!kMobile) const SizedBox(width: 16),
          Expanded(
            child: Text(running ? 'running · pid $pid' : statusLabel,
                style: TS.meta(failed ? AppColors.danger : AppColors.fg3)),
          ),
          if (kMobile) ...[
            _ChipBtn(open ? 'Hide log' : 'Log', () => _toggleLog(id)),
            if (running) ...[
              SizedBox(width: S.s8),
              _ChipBtn('Stop', () => _kill(id, cmd)),
            ],
          ],
        ]),
        if (open && _logFailed && !_logLoading)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 0, 0),
            child: Row(children: [
              Expanded(
                child: Text('Could not load the log',
                    style: sans(13, color: AppColors.fg2)),
              ),
              _ChipBtn('Retry log', () => _loadLog(id)),
            ]),
          )
        else if (open) ...[
          SizedBox(height: S.s8),
          Container(
            constraints: const BoxConstraints(maxHeight: 240),
            width: double.infinity,
            padding: EdgeInsets.all(S.s12),
            decoration: BoxDecoration(
                color: kMobile ? AppColors.canvas : AppColors.bg,
                borderRadius: BorderRadius.circular(R.md)),
            child: _logLoading
                ? const Center(child: DelayedSpinner(size: 16))
                : SingleChildScrollView(
                    child: SelectableText(
                        _log.trim().isEmpty ? '(empty)' : _log,
                        style: TS.codeSmall(AppColors.fg2))),
          ),
        ],
      ]),
    );
  }
}

/// Pill drawn at 30px (28 on desktop) inside a 44px hit area, as in the shots.
class _ChipBtn extends StatelessWidget {
  final String label;
  final VoidCallback onTap;
  final bool danger;
  const _ChipBtn(this.label, this.onTap, {this.danger = false});

  @override
  Widget build(BuildContext context) => TapDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: SizedBox(
          height: kMobile ? 44 : 32,
          child: Center(
            child: Container(
              height: kMobile ? 30 : 28,
              padding: EdgeInsets.symmetric(horizontal: S.s12),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                  color: AppColors.surface3,
                  borderRadius:
                      BorderRadius.circular(kMobile ? R.pill : R.of(6))),
              foregroundDecoration: Desk.buttonOutline(R.of(6)),
              child: Text(label,
                  style: sans(kMobile ? 13 : 12,
                      weight: kMobile ? W.strong : null,
                      color: danger ? AppColors.danger : AppColors.fg2)),
            ),
          ),
        ),
      );
}
