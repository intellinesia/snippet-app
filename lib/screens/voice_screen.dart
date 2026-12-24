import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:record/record.dart';
import '../api.dart';
import '../desktop_layout.dart';
import '../models.dart';
import '../inline_flow.dart';
import '../plain_error.dart';
import '../platform.dart';
import '../inline_key_row.dart';
import '../settings_form.dart';
import '../settings_guard.dart';
import '../settings_saves.dart';
import '../theme.dart';
import '../voice_picker.dart';
import '../voiceprint_enrol.dart';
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
  EnrolPhase _phase = EnrolPhase.idle;
  String? _enrolError;
  bool _manageOpen = false;
  AudioRecorder? _sampleRecorder;
  StreamSubscription<Uint8List>? _sampleSub;
  Timer? _tick;
  BytesBuilder _chunks = BytesBuilder(copy: false);
  double _rawLevel = 0;
  double _smooth = 0;
  List<double> _levels = List.filled(12, 0.0);
  final ValueNotifier<EnrolLive> _live = ValueNotifier(
    EnrolLive(Duration.zero, List.filled(12, 0.0)),
  );

  @override
  void dispose() {
    _tick?.cancel();
    final sub = _sampleSub;
    final rec = _sampleRecorder;
    _sampleSub = null;
    _sampleRecorder = null;
    sub?.cancel();
    rec?.dispose();
    _phrases.dispose();
    _live.dispose();
    super.dispose();
  }

  void _resetLive() => _live.value = const EnrolLive(Duration.zero, [
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
      ]);

  Future<void> _teardownRecorder() async {
    _tick?.cancel();
    _tick = null;
    final sub = _sampleSub;
    final rec = _sampleRecorder;
    _sampleSub = null;
    _sampleRecorder = null;
    await sub?.cancel();
    try {
      await rec?.stop();
    } catch (_) {}
    await rec?.dispose();
  }

  Future<void> _startSample() async {
    if (_busy || _phase != EnrolPhase.idle) return;
    final rec = AudioRecorder();
    _sampleRecorder = rec;
    setState(() => _enrolError = null);
    try {
      final permitted = await rec.hasPermission();
      if (!mounted) return;
      if (!permitted) {
        await _teardownRecorder();
        if (mounted) {
          setState(
            () => _enrolError =
                'Microphone access is off. Allow it in system settings, then retry.',
          );
        }
        return;
      }
      _chunks = BytesBuilder(copy: false);
      _rawLevel = 0;
      _smooth = 0;
      _levels = List.filled(12, 0.0);
      _resetLive();
      final stream = await rec.startStream(
        const RecordConfig(
          encoder: AudioEncoder.pcm16bits,
          sampleRate: 16000,
          numChannels: 1,
          androidConfig: AndroidRecordConfig(manageBluetooth: false),
        ),
      );
      if (!mounted) return;
      _sampleSub = stream.listen((data) {
        _chunks.add(data);
        _rawLevel = pcmLevel(data);
      });
      final clock = Stopwatch()..start();
      _tick = Timer.periodic(const Duration(milliseconds: 60), (_) {
        _smooth = _rawLevel > _smooth
            ? _smooth + (_rawLevel - _smooth) * 0.6
            : _smooth * 0.8;
        _levels = [..._levels.skip(1), _smooth];
        _live.value = EnrolLive(clock.elapsed, _levels);
        if (clock.elapsed >= kEnrolMax) _finishSample();
      });
      if (mounted) setState(() => _phase = EnrolPhase.recording);
    } catch (e) {
      await _teardownRecorder();
      if (mounted) setState(() => _enrolError = "Couldn't start recording: ${thrownText(e)}");
    }
  }

  Future<void> _cancelSample() async {
    await _teardownRecorder();
    if (mounted) setState(() => _phase = EnrolPhase.idle);
  }

  Future<void> _finishSample() async {
    if (_phase != EnrolPhase.recording) return;
    _phase = EnrolPhase.saving;
    await _teardownRecorder();
    if (!mounted) return;
    setState(() {});
    final audio = _chunks.takeBytes();
    if (voicedDuration(audio) < kEnrolMinVoiced) {
      setState(() {
        _phase = EnrolPhase.idle;
        _enrolError = kEnrolTooQuiet;
      });
      return;
    }
    await _enroll(
      () => widget.client.enrollVoiceprint(
        audioBytes: audio,
        label: 'Sample ${(_ambient?.voiceprints.length ?? 0) + 1}',
      ),
    );
  }

  Future<void> _enroll(Future<AmbientSettings> Function() call) async {
    setState(() {
      _phase = EnrolPhase.saving;
      _enrolError = null;
    });
    try {
      final next = await call();
      if (!mounted) return;
      setState(() => _ambient = next);
    } catch (e) {
      final msg = thrownText(e);
      if (mounted) {
        setState(
          () => _enrolError = msg.contains('Not enough')
              ? kEnrolTooQuiet
              : "Couldn't save that sample: ${kMobile ? msg.replaceFirst('Exception: ', '') : msg}",
        );
      }
    } finally {
      if (mounted) setState(() => _phase = EnrolPhase.idle);
    }
  }

  Future<void> _enrollFromRecent() async {
    if (_busy || _phase != EnrolPhase.idle) return;
    await _enroll(
      () => widget.client.enrollVoiceprint(
        fromRecent: true,
        label: 'Sample ${(_ambient?.voiceprints.length ?? 0) + 1}',
      ),
    );
  }

  Future<void> _deleteVoiceprint(String? id) async {
    if (_busy) return;
    Future<void> send() async {
      final next = await widget.client.deleteVoiceprint(id: id);
      if (!mounted) return;
      setState(() => _ambient = next);
      toast(context, id == null ? 'Cleared voice samples' : 'Removed sample');
    }

    if (!kMobile) {
      await saveRow('samples', null, send);
      return;
    }
    setState(() => _busy = true);
    try {
      await send();
    } catch (e) {
      if (mounted) toast(context, "Couldn't remove sample: ${thrownText(e)}", danger: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void initState() {
    super.initState();
    _load();
    _loadAmbient();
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

  Future<void> _removeRule(String id, String label) => _ask(
        'rule:$id',
        'Remove rule?',
        'Lead will stop applying "$label".',
        'Remove',
        () => _recAct(
            'rule:$id', null, () => widget.client.setRecording(removeRule: id),
            done: 'Rule removed'),
      );

  Future<void> _removeWindow(String id, String label) => _ask(
        'window:$id',
        'Remove window?',
        'Lead will stop applying "$label".',
        'Remove',
        () => _recAct('window:$id', null,
            () => widget.client.setRecording(removeWindow: id),
            done: 'Window removed'),
      );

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

  String _snoozeLabel(RecordingPolicy r) {
    final until = r.snoozeUntil;
    if (until == null) return 'Off';
    final left = until - DateTime.now().millisecondsSinceEpoch;
    if (left <= 0) return 'Off';
    final mins = (left / 60000).ceil();
    if (mins < 60) return '$mins min left';
    final h = mins ~/ 60;
    return mins % 60 == 0 ? '$h h left' : '$h h ${mins % 60} min left';
  }

  int _untilTomorrowMinutes() {
    final n = DateTime.now();
    final t = DateTime(n.year, n.month, n.day + 1);
    return t.difference(n).inMinutes + 1;
  }

  String _retentionLabel(int d) => d == 0 ? 'Forever' : '$d days';

  List<Widget> _recordingGroups() {
    final r = _rec;
    if (r == null) {
      return _failedPart('recording', 'Recording',
          "Couldn't load recording settings", _loadRecording);
    }
    final days = <int>{7, 30, 60, 90, r.retentionDays}.toList()..sort();
    final snoozing = _snoozeLabel(r) != 'Off';
    final keep = shownValue('retention', r.retentionDays);
    const snoozes = [
      (0, 'Off'),
      (60, '1 hour'),
      (240, '4 hours'),
      (-2, 'Until tomorrow'),
    ];
    final ruleRows = <Widget>[
      for (final x in r.rules.where((x) => x.mode != 'ask'))
        _armable(
            'rule:${x.id}',
            SettingsRow(
              label: x.label,
              sub: x.mode == 'auto'
                  ? (x.basis.isEmpty
                      ? 'Always record'
                      : 'Always record · "${x.basis}"')
                  : 'Never record',
              trailing: Btn(
                'Remove',
                small: true,
                variant: BtnVariant.ghost,
                disabled: _busy,
                onTap: () => _removeRule(x.id, x.label),
              ),
            )),
      for (final w in r.windows)
        _armable(
            'window:${w.id}',
            SettingsRow(
              label: w.label,
              sub: w.mode == 'auto'
                  ? (w.basis.isEmpty
                      ? 'Record · ${_when(w.fromMs)} to ${_when(w.toMs)}'
                      : 'Record · "${w.basis}"')
                  : 'Never record · ${_when(w.fromMs)} to ${_when(w.toMs)}',
              trailing: Btn(
                'Remove',
                small: true,
                variant: BtnVariant.ghost,
                disabled: _busy,
                onTap: () => _removeWindow(w.id, w.label),
              ),
            )),
    ];
    return [
      SettingsGroup(
        header: 'Recording',
        footer: 'Snoozing stops automatic recording for a while.',
        children: [
          _saves('snooze', SettingsPickerRow<int>(
            label: 'Snooze',
            icon: 'clock',
            value: snoozes
                    .where((s) =>
                        savingRow('snooze') &&
                        s.$1 == shownValue<int>('snooze', 0))
                    .firstOrNull
                    ?.$2 ??
                _snoozeLabel(r),
            selected: snoozing ? -1 : 0,
            items: snoozes,
            onSelected: (m) => _recAct(
              'snooze',
              m,
              () => widget.client.setRecording(
                snoozeMinutes: m == -2 ? _untilTomorrowMinutes() : m,
              ),
            ),
          )),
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
        header: 'Rules',
        footer: ruleRows.isEmpty
            ? null
            : 'Rules are set by asking Lead.',
        children: ruleRows.isEmpty
            ? [
                SettingsRow(
                  label:
                      'Ask Lead, for example: always record my Monday standup.',
                ),
              ]
            : ruleRows,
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

  AmbientSettings? _ambient;

  bool _voicesLoading = false, _voicesFailed = false;

  AmbientTuning? _tuning;

  Future<void> _loadAmbient() async {
    try {
      final a = await widget.client.getAmbientSettings();
      _loaded('listening', () => _ambient = a);
    } catch (e) {
      _notLoaded('listening', e);
    }
    try {
      final t = await widget.client.ambientTuning();
      _loaded('attention', () => _tuning = t);
    } catch (e) {
      _notLoaded('attention', e);
    }
  }

  Future<void> _setTuning(
          String row, Object value, String profile, {int? minutes}) =>
      _change(row, value, () async {
        final t =
            await widget.client.setAmbientTuning(profile, minutes: minutes);
        if (mounted) setState(() => _tuning = t);
      }, failed: '');

  Widget _attentionGroup(AmbientTuning t) {
    final until = t.expiresAt == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(t.expiresAt! * 1000);
    final hm = until == null ? null : wallClock(until);
    final by = t.setBy == null
        ? null
        : (t.setBy == 'user' ? 'Set by you' : 'Set by ${t.setBy}');
    final sub = [
      ambientProfileDetail(t.profile),
      if (by != null) by,
      if (t.reason != null && t.reason!.isNotEmpty && t.setBy != 'user')
        '"${t.reason}"',
    ].where((x) => x.isNotEmpty).join(' · ');
    final profiles = [
      ...AmbientTuning.profiles,
      if (!AmbientTuning.profiles.contains(t.profile)) t.profile,
    ];
    const lengths = [0, 30, 60, 120, 240];
    String lengthLabel(int m) => m == 0
        ? 'Until changed'
        : m < 60
            ? '$m minutes'
            : '${m ~/ 60} hour${m == 60 ? '' : 's'}';
    return SettingsGroup(
      header: 'Attention',
      footer:
          'How the microphone treats speech. Lead also changes it when you say who is around.',
      children: [
        _saves('profile', SettingsPickerRow<String>(
          label: 'Profile',
          detail: sub.isEmpty || savingRow('profile') ? null : sub,
          icon: 'user',
          value: ambientProfileLabel(shownValue('profile', t.profile)),
          selected: shownValue('profile', t.profile),
          items: [for (final p in profiles) (p, ambientProfileLabel(p))],
          onSelected: (p) => _setTuning('profile', p, p),
        )),
        if (t.profile != 'alone')
          _saves('lasts', SettingsPickerRow<int>(
            label: 'Lasts',
            detail: hm == null ? null : 'Back to Alone at $hm',
            icon: 'timer',
            value: savingRow('lasts')
                ? lengthLabel(shownValue('lasts', 0))
                : hm == null
                    ? 'Until changed'
                    : 'Until $hm',
            selected: hm == null ? 0 : -1,
            items: [for (final m in lengths) (m, lengthLabel(m))],
            onSelected: (m) => _setTuning('lasts', m, t.profile,
                minutes: m == 0 ? null : m),
          )),
      ],
    );
  }

  Future<void> _openApiKeys() async {
    final client = widget.client;
    await openClassifierApiKeys(context, client);
    if (!mounted || client != widget.client) return;
    try {
      final settings = await client.getAmbientSettings();
      if (mounted && client == widget.client && !_busy) {
        setState(() => _ambient = settings);
      }
    } catch (_) {
      // Keep the last loaded Voice settings. The settings page owns key errors.
    }
  }

  /// A key's row reports its own failure on desktop.
  Future<void> _saveKey(
          {String? assemblyai, String? deepgram, String? rime, String? done}) =>
      kMobile
          ? _saveAmbient('key', null,
              assemblyaiKey: assemblyai,
              deepgramKey: deepgram,
              rimeKey: rime,
              done: done)
          : _sendAmbient(
              assemblyaiKey: assemblyai,
              deepgramKey: deepgram,
              rimeKey: rime,
              done: done);

  Future<void> _saveAmbient(
    String row,
    Object? value, {
    bool? watcherJevEnabled,
    int? timeout,
    List<String>? phrases,
    String? assemblyaiKey,
    String? deepgramKey,
    String? rimeKey,
    String? ttsProvider,
    String? rimeModel,
    String? rimeVoice,
    String? deepgramHost,
    String? ttsVoice,
    int? ttsSpeed,
    String? stt,
    String? done,
  }) =>
      _change(
          row,
          value,
          () => _sendAmbient(
              watcherJevEnabled: watcherJevEnabled,
              timeout: timeout,
              phrases: phrases,
              assemblyaiKey: assemblyaiKey,
              deepgramKey: deepgramKey,
              rimeKey: rimeKey,
              ttsProvider: ttsProvider,
              rimeModel: rimeModel,
              rimeVoice: rimeVoice,
              deepgramHost: deepgramHost,
              ttsVoice: ttsVoice,
              ttsSpeed: ttsSpeed,
              stt: stt,
              done: done));

  Future<void> _sendAmbient({
    bool? watcherJevEnabled,
    int? timeout,
    List<String>? phrases,
    String? assemblyaiKey,
    String? deepgramKey,
    String? rimeKey,
    String? ttsProvider,
    String? rimeModel,
    String? rimeVoice,
    String? deepgramHost,
    String? ttsVoice,
    int? ttsSpeed,
    String? stt,
    String? done,
  }) async {
    final next = await widget.client.setAmbientSettings(
      watcherJevEnabled: watcherJevEnabled,
      conversationTimeoutSecs: timeout,
      wakePhrases: phrases,
      assemblyaiKey: assemblyaiKey,
      deepgramKey: deepgramKey,
      rimeKey: rimeKey,
      ttsProvider: ttsProvider,
      rimeModel: rimeModel,
      rimeVoice: rimeVoice,
      deepgramHost: deepgramHost,
      ttsVoice: ttsVoice,
      ttsSpeed: ttsSpeed,
      stt: stt,
    );
    if (!mounted) return;
    setState(() => _ambient = next);
    if (done != null) toast(context, done);
  }

  bool _editingPhrases = false;
  final TextEditingController _phrases = TextEditingController();
  String _phrasesWere = '';

  @override
  bool get draftDirty => _editingPhrases && _phrases.text != _phrasesWere;

  @override
  void discardDraft() => _closePhrases();

  void _closePhrases() {
    clearSave('phrases');
    setState(() => _editingPhrases = false);
  }

  static List<String> _phraseList(String text) => [
        for (final t in text.split(RegExp(r'[\n,]')))
          if (t.trim().isNotEmpty) t.trim(),
      ];

  Widget _phrasesEditor() => CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): () =>
              leaveDraft(_closePhrases),
        },
        child: Padding(
          padding: EdgeInsets.fromLTRB(S.s12, S.s8, S.s12, S.s12),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            TextField(
              controller: _phrases,
              onChanged: (_) => clearSave('phrases'),
              autofocus: true,
              minLines: 3,
              maxLines: 6,
              style: sans(13, color: AppColors.fg1),
              decoration: InputDecoration(
                isDense: true,
                hintText: 'One per line, e.g. snippet',
                hintStyle: sans(13, color: AppColors.fg3),
                filled: true,
                fillColor: AppColors.surface1,
                border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(R.md),
                    borderSide: BorderSide(color: AppColors.lineStrong)),
              ),
            ),
            SizedBox(height: S.s8),
            Row(mainAxisAlignment: MainAxisAlignment.end, children: [
              Btn('Cancel',
                  small: true,
                  variant: BtnVariant.secondary,
                  onTap: _closePhrases),
              SizedBox(width: S.s8),
              Btn('Save', small: true, busy: savingRow('phrases'), onTap: () {
                final phrases = _phraseList(_phrases.text);
                saveRow('phrases', null, () async {
                  await _sendAmbient(phrases: phrases);
                  if (mounted) setState(() => _editingPhrases = false);
                });
              }),
            ]),
          ]),
        ),
      );

  String? _pickerOpen;
  List<PickVoice> _pickerVoices = const [];

  Future<void> _editPhrases(AmbientSettings a) async {
    final text = await promptText(
      context,
      title: 'Wake phrases',
      hint: 'One per line, e.g. snippet',
      initial: a.wakePhrases.join('\n'),
      saveLabel: 'Save',
      maxLines: 6,
    );
    if (text == null || !mounted) return;
    await _saveAmbient('phrases', null, phrases: _phraseList(text));
  }

  String _speedLabel(int pct) =>
      '${(pct / 100).toStringAsFixed(pct % 10 == 0 ? 1 : 2)}×';

  List<Widget> _ambientGroups(AmbientSettings a) {
    final speeds = <int>{90, 100, 110, 115, 125, 135, 150, a.ttsSpeed}.toList()
      ..sort();
    final timeouts = <int>{
      30,
      60,
      90,
      180,
      300,
      a.conversationTimeoutSecs,
    }.toList()
      ..sort();
    final hosts = a.deepgramHosts.isEmpty
        ? [(a.deepgramHost, a.deepgramHost)]
        : a.deepgramHosts;
    final host = shownValue('region', a.deepgramHost);
    final hostLabel = hosts
        .firstWhere((h) => h.$1 == host, orElse: () => (host, host))
        .$2;
    final rimeVoice = shownValue('voice', a.rimeVoice);
    final ttsVoice = shownValue('voice', a.ttsVoice);
    final voice = a.ttsVoices.where((v) => v.model == ttsVoice).firstOrNull;
    final flux = a.stt == 'flux';
    final rime = a.ttsProvider == 'rime';
    Widget key(
      String label,
      bool set,
      String hint,
      Future<void> Function(String) save, {
      bool optional = false,
    }) =>
        InlineKeyRow(
          label: label,
          icon: 'key-round',
          keySet: set,
          hint: hint,
          busy: _busy,
          optional: optional,
          onSave: save,
        );
    final deepgramKey = key(
      'API key',
      a.deepgramKeySet,
      'Paste the key from console.deepgram.com',
      (k) => _saveKey(deepgram: k, done: 'Deepgram key saved'),
    );
    final regionRow = _saves('region', SettingsPickerRow<String>(
      label: 'Region',
      icon: 'map-pin',
      value: hostLabel,
      selected: host,
      items: [for (final h in hosts) (h.$1, h.$2)],
      onSelected: (h) =>
          _saveAmbient('region', h, deepgramHost: h, done: 'Region saved'),
    ));
    // The Deepgram key and region sit in the first group that uses Deepgram.
    final deepgramRows = [deepgramKey, regionRow];

    return [
      SettingsGroup(
        header: kMobile ? 'Listening' : null,
        footer: 'Keys stay on the server. Replies need a Deepgram or Rime key.',
        children: [
          _saves('stt', SettingsPickerRow<String>(
            label: 'Speech recognition',
            icon: 'ear',
            value: shownValue('stt', a.stt) == 'flux'
                ? 'Deepgram Flux'
                : 'AssemblyAI',
            selected: shownValue('stt', a.stt),
            items: const [
              ('assemblyai', 'AssemblyAI'),
              ('flux', 'Deepgram Flux'),
            ],
            onSelected: (v) => _saveAmbient('stt', v,
                stt: v, done: 'Speech recognition saved'),
          )),
          if (flux)
            ...deepgramRows
          else
            key(
              'API key',
              a.assemblyaiKeySet,
              'Paste the key from assemblyai.com/dashboard',
              (k) => _saveKey(assemblyai: k, done: 'AssemblyAI key saved'),
            ),
        ],
      ),
      SettingsGroup(
        header: 'Replies',
        children: [
          _saves('replies', SettingsPickerRow<String>(
            label: 'Reply voice',
            icon: 'audio-lines',
            value: shownValue('replies', a.ttsProvider) == 'rime'
                ? 'Rime'
                : 'Deepgram',
            selected: shownValue('replies', a.ttsProvider),
            items: const [('deepgram', 'Deepgram'), ('rime', 'Rime')],
            onSelected: (v) => _saveAmbient(
              'replies',
              v,
              ttsProvider: v,
              done: v == 'rime'
                  ? 'Replies now use Rime'
                  : 'Replies now use Deepgram',
            ),
          )),
          if (rime) ...[
            _saves('model', SettingsPickerRow<String>(
              label: 'Rime model',
              icon: 'cpu',
              value: shownValue('model', a.rimeModel) == 'coda'
                  ? 'Coda'
                  : 'Mist v3 (fastest)',
              selected: shownValue('model', a.rimeModel),
              items: const [
                ('mistv3', 'Mist v3 (fastest)'),
                ('coda', 'Coda'),
              ],
              onSelected: (m) => _saveAmbient(
                'model',
                m,
                rimeModel: m,
                rimeVoice: m == 'coda' ? 'lyra' : 'cove',
                done: 'Rime model saved',
              ),
            )),
            _saves('voices', failed: "Couldn't load the voices",
                _saves('voice', SettingsPickerRow<void>(
              label: 'Voice',
              detail: _voicesLoading
                  ? 'Loading voices…'
                  : _voicesFailed
                      ? "Couldn't load the voices. Tap to retry"
                      : null,
              icon: 'mic',
              value: rimeVoice.isEmpty
                  ? 'Choose'
                  : rimeVoice[0].toUpperCase() + rimeVoice.substring(1),
              onTap: _busy
                  ? null
                  : () async {
                      if (!kMobile) {
                        await saveRow('voices', null, () async {
                          final list = await rimeVoices(a.rimeModel);
                          if (list.isEmpty) {
                            throw 'The voice list is not available.';
                          }
                          if (!mounted) return;
                          setState(() {
                            _pickerOpen = 'rime';
                            _pickerVoices = list;
                          });
                        });
                        return;
                      }
                      if (_voicesLoading) return;
                      setState(() {
                        _voicesLoading = true;
                        _voicesFailed = false;
                      });
                      final list = await rimeVoices(a.rimeModel);
                      if (!mounted) return;
                      setState(() {
                        _voicesLoading = false;
                        _voicesFailed = list.isEmpty;
                      });
                      // The model changed while its voices were loading.
                      if (list.isEmpty || _ambient?.rimeModel != a.rimeModel) {
                        return;
                      }
                      final v = await showVoicePicker(
                        context,
                        title: 'Rime voice',
                        voices: list,
                        selected: a.rimeVoice,
                      );
                      if (v != null && mounted) {
                        await _saveAmbient('voice', v,
                            rimeVoice: v, done: 'Voice saved');
                      }
                    },
            ))),
            if (_pickerOpen == 'rime')
              InlineVoicePicker(
                voices: _pickerVoices,
                selected: a.rimeVoice,
                onClose: () => setState(() => _pickerOpen = null),
                onPick: (v) {
                  setState(() => _pickerOpen = null);
                  _saveAmbient('voice', v, rimeVoice: v, done: 'Voice saved');
                },
              ),
          ] else if (a.ttsVoices.isNotEmpty)
            _saves('voice', SettingsPickerRow<void>(
              label: 'Voice',
              icon: 'mic',
              value: voice?.name ?? ttsVoice,
              onTap: _busy
                  ? null
                  : () async {
                      final all = [
                        for (final t in a.ttsVoices)
                          PickVoice(
                            t.model,
                            t.name,
                            sub: '${t.accent} · ${t.gender.toLowerCase()}',
                            group: t.gender,
                          ),
                      ];
                      if (!kMobile) {
                        setState(() {
                          _pickerOpen = 'deepgram';
                          _pickerVoices = all;
                        });
                        return;
                      }
                      final v = await showVoicePicker(
                        context,
                        title: 'Deepgram voice',
                        voices: all,
                        selected: a.ttsVoice,
                      );
                      if (v != null && mounted) {
                        await _saveAmbient('voice', v,
                            ttsVoice: v, done: 'Voice saved');
                      }
                    },
            )),
          if (_pickerOpen == 'deepgram')
            InlineVoicePicker(
              voices: _pickerVoices,
              selected: a.ttsVoice,
              onClose: () => setState(() => _pickerOpen = null),
              onPick: (v) {
                setState(() => _pickerOpen = null);
                _saveAmbient('voice', v, ttsVoice: v, done: 'Voice saved');
              },
            ),
          _saves('speed', SettingsPickerRow<int>(
            label: 'Speech speed',
            icon: 'gauge',
            value: _speedLabel(shownValue('speed', a.ttsSpeed)),
            selected: shownValue('speed', a.ttsSpeed),
            items: [for (final s in speeds) (s, _speedLabel(s))],
            onSelected: (s) => _saveAmbient('speed', s,
                ttsSpeed: s, done: 'Speech speed saved'),
          )),
          if (rime)
            key(
              'API key',
              a.rimeKeySet,
              'Paste the key from rime.ai',
              (k) => _saveKey(rime: k, done: 'Rime key saved'),
            )
          else if (!flux)
            ...deepgramRows,
        ],
      ),
      if (_tuning != null)
        _attentionGroup(_tuning!)
      else
        ..._failedPart('attention', 'Attention',
            "Couldn't load attention settings", _loadAmbient),
      SettingsGroup(
        children: [
          SettingsPickerRow<void>(
            label: 'Wake phrases',
            icon: 'message-circle',
            value: a.wakePhrases.isEmpty ? 'None' : a.wakePhrases.join(', '),
            onTap: () => kMobile
                ? _editPhrases(a)
                : _editingPhrases
                    ? leaveDraft(_closePhrases)
                    : setState(() {
                        _phrasesWere =
                            _phrases.text = a.wakePhrases.join('\n');
                        _editingPhrases = true;
                      }),
          ),
          if (_editingPhrases) _saves('phrases', _phrasesEditor()),
          _saves('silence', SettingsPickerRow<int>(
            label: 'Ends after silence',
            icon: 'timer',
            value: _lengthLabel(
                shownValue('silence', a.conversationTimeoutSecs)),
            selected: shownValue('silence', a.conversationTimeoutSecs),
            items: [for (final s in timeouts) (s, _lengthLabel(s))],
            onSelected: (s) => _saveAmbient('silence', s, timeout: s),
          )),
        ],
      ),
      ..._recordingGroups(),
      _saves('samples', failed: "Couldn't remove the sample", VoiceprintGroup(
        ambient: a,
        phase: _phase,
        live: _live,
        manageOpen: _manageOpen,
        busy: _busy || savingRow('samples'),
        error: _enrolError,
        onRecord: _startSample,
        onStop: _finishSample,
        onCancel: _cancelSample,
        onRecent: _enrollFromRecent,
        onToggleManage: () => setState(() => _manageOpen = !_manageOpen),
        onRemove: _deleteVoiceprint,
        onClear: () => _deleteVoiceprint(null),
      )),
      SettingsGroup(
        header: a.watcherJevEnabled != null ? 'Voice classifier' : null,
        children: [
          if (a.watcherJevEnabled case final bool jevEnabled)
            _saves('jev', SettingsRow(
              key: const ValueKey('voice-jev-consent'),
              label: 'Use Jev for Voice',
              sub: [
                a.watcherChatContext
                    ? 'When on, Jev receives speech transcripts, recent Lead chat, and tool activity.'
                    : 'When on, Jev receives speech transcripts.',
                if (!a.watcherKeySet && !jevEnabled) 'Add a Jev key first.',
              ].join(' '),
              trailing: SettingsSwitch(
                value: shownValue('jev', jevEnabled),
                onChanged: _busy || (!a.watcherKeySet && !jevEnabled)
                    ? null
                    : (value) =>
                        _saveAmbient('jev', value, watcherJevEnabled: value),
              ),
            )),
          SettingsRow(
            label: 'API keys',
            sub: 'Manage the Jev key in Accounts.',
            chevron: true,
            onTap: _openApiKeys,
          ),
        ],
      ),
    ];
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
      if (_ambient != null)
        ..._ambientGroups(_ambient!)
      else
        ..._failedPart('listening', 'Listening and replies',
            "Couldn't load listening settings", _loadAmbient),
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
