import 'package:flutter/material.dart';
import '../api.dart';
import '../desktop_layout.dart';
import '../models.dart';
import '../inline_flow.dart';
import '../platform.dart';
import '../settings_form.dart';
import '../theme.dart';
import '../voice_rooms/passive_settings.dart';
import '../widgets.dart';
import 'classifier_settings.dart';
import 'shell_nav.dart';
import '../clock.dart';

String _lengthLabel(int seconds) =>
    seconds % 60 == 0 ? '${seconds ~/ 60} min' : '$seconds s';

class VoiceScreen extends StatefulWidget {
  const VoiceScreen({
    super.key,
    required this.client,
    this.embedded = false,
    this.onBack,
  });

  final DaemonClient client;
  final bool embedded;
  final VoidCallback? onBack;

  @override
  State<VoiceScreen> createState() => _VoiceScreenState();
}

class _VoiceScreenState extends State<VoiceScreen> {
  VoiceSettings? _voice;
  Object? _error;
  bool _busy = false;
  @override
  void initState() {
    super.initState();
    _load();
    _loadRecording();
  }

  Future<void> _load() async {
    try {
      final c = await widget.client.getConfig(force: true);
      if (mounted) {
        setState(() {
          _voice = c.voice;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _save({bool? enabled, int? maxSeconds, String? done}) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final next = await widget.client.setVoice(
        enabled: enabled,
        maxSeconds: maxSeconds,
      );
      if (!mounted) return;
      setState(() => _voice = next);
      if (done != null) toast(context, done);
    } catch (e) {
      if (mounted) toast(context, "Couldn't save: $e", danger: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  RecordingPolicy? _rec;

  Future<void> _loadRecording() async {
    try {
      final r = await widget.client.getRecording();
      if (mounted) setState(() => _rec = r);
    } catch (_) {}
  }

  Future<void> _recAct(
    Future<RecordingPolicy?> Function() call, {
    String? done,
  }) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final next = await call();
      if (!mounted) return;
      if (next != null) setState(() => _rec = next);
      if (done != null) toast(context, done);
    } catch (e) {
      if (mounted) toast(context, "Couldn't save: $e", danger: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  ({
    String key,
    String title,
    String body,
    String label,
    Future<void> Function() run
  })? _armed;

  /// Phone: a confirm sheet. Desktop: arms an in-place strip on the row.
  Future<void> _ask(String key, String title, String body, String label,
      Future<void> Function() run) async {
    if (!kMobile) {
      setState(() => _armed =
          (key: key, title: title, body: body, label: label, run: run));
      return;
    }
    final ok = await confirmAction(context,
        title: title, body: body, confirmLabel: label);
    if (ok && mounted) await run();
  }

  Widget _armable(String key, Widget row) {
    final armed = _armed;
    if (armed == null || armed.key != key) return row;
    return InlineConfirmStrip(
      title: armed.title,
      body: armed.body,
      confirmLabel: armed.label,
      onCancel: () {
        if (mounted && _armed?.key == key) setState(() => _armed = null);
      },
      onConfirm: () {
        setState(() => _armed = null);
        armed.run();
      },
    );
  }

  Future<void> _deleteRecording(RecordingEntry e, bool redact) => _ask(
        'rec:${e.id}',
        redact ? 'Redact recording?' : 'Delete recording?',
        redact
            ? 'The transcript is kept but its text is removed.'
            : 'This recording is deleted for good.',
        redact ? 'Redact' : 'Delete',
        () => _recAct(() async {
          await widget.client
              .deleteRecording(e.id, redact ? 'redact' : 'delete');
          return widget.client.getRecording();
        }, done: redact ? 'Recording redacted' : 'Recording deleted'),
      );

  static String _clock(DateTime t) => wallClock(t);

  static String _when(int ms) {
    final t = DateTime.fromMillisecondsSinceEpoch(ms);
    const m = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    return '${m[t.month - 1]} ${t.day}, ${_clock(t)}';
  }

  String _retentionLabel(int d) => d == 0 ? 'Forever' : '$d days';

  List<Widget> _recordingGroups() {
    final r = _rec;
    if (r == null) return const [];
    final days = <int>{7, 30, 60, 90, r.retentionDays}.toList()..sort();
    return [
      SettingsGroup(
        header: 'Recording history',
        footer: 'The Passive experiment does not record or create transcripts.',
        children: [
          SettingsPickerRow<int>(
            label: 'Keep recordings',
            icon: 'archive',
            value: _retentionLabel(r.retentionDays),
            selected: r.retentionDays,
            items: [
              for (final d in days.where((d) => d > 0)) (d, _retentionLabel(d)),
              (0, 'Forever'),
            ],
            onSelected: (d) =>
                _recAct(() => widget.client.setRecording(retentionDays: d)),
          ),
        ],
      ),
      SettingsGroup(
        header: 'Recordings',
        children: r.recordings.isEmpty
            ? const [SettingsRow(label: 'No recordings yet')]
            : [
                for (final e in r.recordings)
                  _armable(
                      'rec:${e.id}',
                      SettingsRow(
                        label: _when(e.started),
                        sub: '${e.lines} ${e.lines == 1 ? 'line' : 'lines'}',
                        trailing: SettingsPopup<String>(
                          label: 'Manage',
                          selected: '',
                          items: const [
                            ('delete', 'Delete'),
                            ('redact', 'Redact')
                          ],
                          onSelected: (m) => _deleteRecording(e, m == 'redact'),
                        ),
                      )),
              ],
      ),
    ];
  }

  Future<void> _openApiKeys() {
    final client = widget.client;
    return openClassifierApiKeys(context, client,
        isCurrent: () => mounted && identical(client, widget.client));
  }

  List<Widget> _groups(VoiceSettings v) {
    final lengths = <int>{
      60,
      120,
      180,
      300,
      600,
      v.maxSeconds,
    }.where((s) => s >= v.minSeconds && s <= v.maxSecondsLimit).toList()
      ..sort();
    return [
      PassiveVoiceSettings(client: widget.client),
      ..._recordingGroups(),
      SettingsGroup(
        header: 'Voice notes',
        children: [
          SettingsRow(
            label: 'Voice notes',
            icon: 'mic',
            trailing: SettingsSwitch(
              value: v.enabled,
              onChanged: _busy ? null : (on) => _save(enabled: on),
            ),
          ),
          SettingsPickerRow<int>(
            label: 'Longest note',
            icon: 'clock',
            value: _lengthLabel(v.maxSeconds),
            selected: v.maxSeconds,
            items: [for (final s in lengths) (s, _lengthLabel(s))],
            onSelected: (s) => _save(maxSeconds: s),
          ),
        ],
      ),
      SettingsGroup(
        children: [
          SettingsRow(
            label: 'API keys',
            sub: 'Manage classifier keys in Accounts.',
            chevron: true,
            onTap: _openApiKeys,
          ),
        ],
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final v = _voice;
    if (!kMobile && widget.embedded && widget.onBack == null) {
      if (v == null) {
        return SettingsGroup(
          children: [
            _error == null
                ? const SettingsRow(label: 'Loading voice settings…')
                : SettingsRow(
                    label: "Couldn't load voice settings",
                    sub: '$_error',
                    danger: true,
                    trailing: Btn(
                      'Retry',
                      small: true,
                      variant: BtnVariant.secondary,
                      onTap: _load,
                    ),
                  ),
          ],
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: _groups(v),
      );
    }
    final Widget body;
    if (v == null) {
      body = _error == null
          ? const ListSkeleton()
          : EmptyState(
              icon: 'alert-triangle',
              title: "Couldn't load voice settings",
              body: '$_error',
              action: Btn('Retry', small: true, onTap: _load),
            );
    } else {
      body = ListView(
        padding: kMobile
            // 16, not the shared 12 gutter: sibling Settings pages sit at 16.
            ? EdgeInsets.fromLTRB(S.s16, S.s8, S.s16, S.s40)
            // Desktop matches the other Settings pages: 24 in, 18 down.
            : const EdgeInsets.fromLTRB(24, 18, 24, 40),
        children: _groups(v),
      );
    }
    final child = kMobile ? CardGroupScope(child: body) : body;
    if (widget.embedded && widget.onBack != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (kMobile)
            SettingsHeader(
              title: 'Voice',
              compact: true,
              onBack: widget.onBack!,
            )
          else
            NavBackRow(title: 'Voice', onBack: widget.onBack!),
          Expanded(child: child),
        ],
      );
    }
    return child;
  }
}
