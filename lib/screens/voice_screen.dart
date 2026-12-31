import 'package:flutter/material.dart';
import '../api.dart';
import '../desktop_layout.dart';
import '../models.dart';
import '../inline_flow.dart';
import '../plain_error.dart';
import '../platform.dart';
import '../settings_form.dart';
import '../settings_guard.dart';
import '../settings_saves.dart';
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

class _VoiceScreenState extends State<VoiceScreen>
    with SettingsDraft, SettingsSaves {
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

  /// Saves one row. Desktop shows [value] on it meanwhile and any failure
  /// under it; phones hold the page and say so in a toast.
  Future<void> _change(
      String row, Object? value, Future<void> Function() send,
      {String failed = "Couldn't save: "}) async {
    if (!kMobile) {
      await saveRow(row, value, send);
      return;
    }
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await send();
    } catch (e) {
      if (mounted) toast(context, '$failed${thrownText(e)}', danger: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _saves(String row, Widget child,
          {String failed = "Couldn't save"}) =>
      kMobile ? child : savedRow(row, child, failed: failed);

  Future<void> _save({bool? enabled, int? maxSeconds}) =>
      _change(enabled != null ? 'notes' : 'longest', enabled ?? maxSeconds,
          () async {
        final next = await widget.client.setVoice(
          enabled: enabled,
          maxSeconds: maxSeconds,
        );
        if (mounted) setState(() => _voice = next);
      });

  RecordingPolicy? _rec;

  Future<void> _loadRecording() async {
    try {
      final r = await widget.client.getRecording();
      _loaded('recording', () => _rec = r);
    } catch (e) {
      _notLoaded('recording', e);
    }
  }

  final _missing = <String, Object>{};

  void _loaded(String part, VoidCallback keep) {
    if (!mounted) return;
    setState(() {
      _missing.remove(part);
      keep();
    });
  }

  void _notLoaded(String part, Object error) {
    // An older service has no such settings to load.
    if (!mounted || '$error'.contains('(HTTP 404)')) return;
    setState(() => _missing[part] = error);
  }

  List<Widget> _failedPart(
          String part, String header, String label, VoidCallback retry) =>
      [
        if (_missing[part] case final error?)
          SettingsGroup(header: header, children: [
            SettingsFailed(label, error: error, onRetry: retry),
          ]),
      ];

  Future<void> _recAct(
    String row,
    Object? value,
    Future<RecordingPolicy?> Function() call, {
    String? done,
  }) =>
      _change(row, value, () async {
        final next = await call();
        if (!mounted) return;
        if (next != null) setState(() => _rec = next);
        if (done != null) toast(context, done);
      });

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
    if (armed == null || armed.key != key) return _saves(key, row);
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
        () => _recAct('rec:${e.id}', null, () async {
          await widget.client
              .deleteRecording(e.id, redact ? 'redact' : 'delete');
          return widget.client.getRecording();
        }, done: redact ? 'Recording redacted' : 'Recording deleted'),
      );

  static String _clock(DateTime t) => wallClock(t);

  static String _when(int ms) {
    if (ms == 0) return 'Time unknown';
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
    if (r == null) {
      return _failedPart('recording', 'Recording',
          "Couldn't load recording settings", _loadRecording);
    }
    final days = <int>{7, 30, 60, 90, r.retentionDays}.toList()..sort();
    final keep = shownValue('retention', r.retentionDays);
    return [
      SettingsGroup(
        header: 'Recording history',
        footer: 'The Passive experiment does not record or create transcripts.',
        children: [
          _saves('retention', SettingsPickerRow<int>(
            label: 'Keep recordings',
            icon: 'archive',
            value: _retentionLabel(keep),
            selected: keep,
            items: [
              for (final d in days.where((d) => d > 0)) (d, _retentionLabel(d)),
              (0, 'Forever'),
            ],
            onSelected: (d) => _recAct('retention', d,
                () => widget.client.setRecording(retentionDays: d)),
          )),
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
          _saves('notes', SettingsRow(
            label: 'Voice notes',
            icon: 'mic',
            trailing: SettingsSwitch(
              value: shownValue('notes', v.enabled),
              onChanged: _busy ? null : (on) => _save(enabled: on),
            ),
          )),
          _saves('longest', SettingsPickerRow<int>(
            label: 'Longest note',
            icon: 'clock',
            value: _lengthLabel(shownValue('longest', v.maxSeconds)),
            selected: shownValue('longest', v.maxSeconds),
            items: [for (final s in lengths) (s, _lengthLabel(s))],
            onSelected: (s) => _save(maxSeconds: s),
          )),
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
                : SettingsFailed("Couldn't load voice settings",
                      error: _error, onRetry: _load),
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
              body: thrownText(_error!),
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
