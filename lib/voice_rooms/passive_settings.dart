import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:record/record.dart';

import '../ambient/hold.dart';
import '../api.dart';
import '../desktop_layout.dart' show SettingsChromeScope;
import '../platform.dart';
import '../settings_form.dart';
import '../theme.dart';
import '../widgets.dart';
import 'passive_capture.dart';
import 'passive_native.dart';

Future<bool> _passivePermission(bool request) async {
  if (kIsWeb) return true;
  if (!kMobile) {
    // A Mac that was never asked has to be asked here: capture itself only
    // checks, and would say access is off.
    final recorder = AudioRecorder();
    try {
      return await recorder.hasPermission(request: request);
    } finally {
      await recorder.dispose();
    }
  }
  final status = request
      ? await Permission.microphone.request()
      : await Permission.microphone.status;
  return status.isGranted;
}

/// What this machine's service can do, as far as the page knows.
enum _Support {
  checking,

  /// The browser build has no way to stream the microphone.
  browser,

  /// The microphone must not cross the network in the clear.
  insecure,

  /// The check itself failed; [_PassiveVoiceSettingsState._checkError] says how.
  unreachable,

  /// The service is from before passive listening.
  oldService,
  off,
  needsKey,
  ready,
}

/// Passive listening: start and stop, what the microphone is doing, and the
/// notes suggested so far. Everything ends with the page.
class PassiveVoiceSettings extends StatefulWidget {
  const PassiveVoiceSettings({
    super.key,
    required this.client,
    this.captureFactory = nativePassiveCapture,
    this.permission = _passivePermission,
  });

  final DaemonClient client;

  @visibleForTesting
  final PassiveCaptureController Function(DaemonClient) captureFactory;

  @visibleForTesting
  final Future<bool> Function(bool request) permission;

  @override
  State<PassiveVoiceSettings> createState() => _PassiveVoiceSettingsState();
}

class _PassiveVoiceSettingsState extends State<PassiveVoiceSettings>
    with WidgetsBindingObserver {
  PassiveCaptureController? _capture;
  StreamSubscription<PassiveCaptureStatus>? _sub;
  _Support _support = _Support.checking;
  Object? _checkError;

  /// Whether this machine suggests notes, or only takes the audio.
  bool _suggests = false;
  bool _confirming = false;
  bool _foreground = true;
  bool _routeVisible = true;
  int _consentEpoch = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    AmbientHold.recording.addListener(_manualRecordingChanged);
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _foreground = lifecycle == null || lifecycle == AppLifecycleState.resumed;
    unawaited(_load(widget.client));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // isCurrentOf subscribes to route changes, including routes on top of
    // settings which leave this widget mounted. No route means an embedded pane.
    _routeVisible = ModalRoute.isCurrentOf(context) ?? true;
    final phase = _capture?.status.phase;
    if (!_routeVisible &&
        (phase == PassiveCapturePhase.connecting ||
            phase == PassiveCapturePhase.listening)) {
      _consentEpoch++;
      unawaited(_capture?.stop(PassiveCaptureError.left));
    }
  }

  @override
  void didUpdateWidget(PassiveVoiceSettings oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(widget.client, oldWidget.client)) {
      _forget();
      unawaited(_load(widget.client));
    }
  }

  Future<void> _load(DaemonClient client) async {
    void settle(_Support support, [Object? error]) {
      if (!mounted || !identical(client, widget.client)) return;
      setState(() {
        _support = support;
        _checkError = error;
      });
    }

    if (kIsWeb) {
      _support = _Support.browser;
      return;
    }
    if (!passiveDaemonAddressAllowed(client.baseUrl)) {
      _support = _Support.insecure;
      return;
    }
    try {
      final caps = await client.voiceRooms.capabilities();
      if (!mounted || !identical(client, widget.client)) return;
      if (!caps.supportsPassiveInput) {
        return settle(!caps.known
            ? _Support.oldService
            : caps.needsKey
                ? _Support.needsKey
                : _Support.off);
      }
      final capture = widget.captureFactory(client);
      _capture = capture;
      _suggests = caps.passiveProposalsReady;
      _sub = capture.statuses.listen((_) {
        if (mounted && identical(_capture, capture)) setState(() {});
      });
      settle(_Support.ready);
    } catch (e) {
      settle(_Support.unreachable, e);
    }
  }

  void _retry() {
    setState(() => _support = _Support.checking);
    unawaited(_load(widget.client));
  }

  void _manualRecordingChanged() {
    if (AmbientHold.recording.value) {
      _consentEpoch++;
      unawaited(_capture?.stop(PassiveCaptureError.voiceNote));
    }
  }

  void _forget() {
    _consentEpoch++;
    unawaited(_sub?.cancel());
    _sub = null;
    unawaited(_capture?.dispose());
    _capture = null;
    _support = _Support.checking;
    _suggests = false;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    // A decision left open when the app backgrounded isn't a new opt-in.
    if (!_foreground) {
      _consentEpoch++;
      unawaited(_capture?.stop(PassiveCaptureError.left));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    AmbientHold.recording.removeListener(_manualRecordingChanged);
    _forget();
    super.dispose();
  }

  Future<void> _start() async {
    final capture = _capture;
    if (!_foreground || !_routeVisible || _confirming || capture == null)
      return;
    if (AmbientHold.recording.value) {
      toast(
        context,
        'Finish your voice note first.',
      );
      return;
    }
    _confirming = true;
    final consentEpoch = _consentEpoch;
    try {
      final approved = await confirmAction(
        context,
        title: 'Start listening?',
        body: 'Nearby speech goes through this machine to Google Gemini, so '
            'make sure people around you agree. Snippet saves no audio or '
            'transcript, and Lead never speaks.',
        confirmLabel: 'Start listening',
        danger: false,
      );
      bool stillApproved() =>
          mounted &&
          _foreground &&
          (ModalRoute.of(context)?.isCurrent ?? true) &&
          _consentEpoch == consentEpoch &&
          identical(_capture, capture) &&
          !AmbientHold.recording.value;
      if (!approved || !stillApproved()) return;
      final permissionAlreadyGranted = await widget.permission(false);
      if (!stillApproved()) return;
      if (!permissionAlreadyGranted) {
        final granted = await widget.permission(true);
        if (mounted &&
            identical(_capture, capture) &&
            _foreground &&
            (ModalRoute.of(context)?.isCurrent ?? true)) {
          toast(
            context,
            granted
                ? 'Microphone allowed. Press Start when you\'re ready.'
                : 'Microphone access is off. Allow it in system settings.',
          );
        }
        // System permission is not consent to stream. A fresh foreground
        // Start is necessary after the OS prompt, even on approval.
        return;
      }
      await capture.start(targetAgent: 'lead');
    } catch (_) {
      if (mounted && identical(_capture, capture) && _foreground) {
        toast(context, "Couldn't check microphone access.");
      }
    } finally {
      _confirming = false;
    }
  }

  static const _name = 'Passive listening';

  Widget _only(Widget row) =>
      SettingsGroup(header: 'Listening', children: [row]);

  @override
  Widget build(BuildContext context) {
    final capture = _capture;
    if (_support == _Support.unreachable) {
      return _only(SettingsFailed("Couldn't check passive listening",
          error: _checkError, onRetry: _retry));
    }
    if (_support != _Support.ready || capture == null) {
      return _only(SettingsRow(
        label: _name,
        icon: 'mic',
        sub: switch (_support) {
          _Support.browser => 'Not available in the browser.',
          _Support.insecure =>
            'Needs a secure connection to this machine, one that starts with https.',
          _Support.oldService => 'Update Snippet on this machine to use it.',
          _Support.needsKey =>
            'This machine has no Gemini key for listening yet.',
          _Support.off => 'Turned off on this machine.',
          _ => 'Checking this machine…',
        },
      ));
    }
    final status = capture.status;
    final phase = status.phase;
    final listening = phase == PassiveCapturePhase.listening;
    final notes = capture.proposals;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _only(SettingsRow(
          label: _name,
          icon: 'mic',
          iconColor: listening ? AppColors.ok : null,
          subWidget: _StatusLine(
            _statusWords(capture),
            live: listening,
            failed: _failed(status),
          ),
          trailing: switch (phase) {
            PassiveCapturePhase.idle => Btn('Start',
                small: true, variant: BtnVariant.secondary, onTap: _start),
            PassiveCapturePhase.connecting => Btn('Cancel',
                small: true,
                variant: BtnVariant.secondary,
                onTap: () => unawaited(capture.stop())),
            PassiveCapturePhase.listening => Btn('Stop',
                small: true,
                variant: BtnVariant.secondary,
                onTap: () => unawaited(capture.stop())),
            PassiveCapturePhase.stopping => const Btn('Stop',
                small: true, variant: BtnVariant.secondary, busy: true),
            PassiveCapturePhase.cleanupBlocked => null,
          },
        )),
        if (listening && capture.previewEnabled)
          SettingsGroup(
            header: 'Suggested notes',
            footer: notes.isEmpty
                ? null
                : 'Only on this page. They clear when you stop.',
            children: [
              if (notes.isEmpty)
                const SettingsRow(
                  label: 'Nothing yet',
                  sub: 'Plans, deadlines and decisions show up here. '
                      'They clear when you stop.',
                ),
              for (final note in notes.reversed)
                SettingsRow(
                  key: ValueKey('note:$note'),
                  label: note,
                  labelWidget: Semantics(
                    liveRegion: true,
                    child: Text(note, style: _noteStyle(context)),
                  ),
                ),
            ],
          ),
      ],
    );
  }

  static TextStyle _noteStyle(BuildContext context) =>
      SettingsChromeScope.flat(context)
          ? sans(14, height: 20 / 14, color: AppColors.fg1)
          : Grouped.titleStyle();

  static bool _failed(PassiveCaptureStatus status) =>
      status.phase == PassiveCapturePhase.cleanupBlocked ||
      switch (status.error) {
        PassiveCaptureError.permission ||
        PassiveCaptureError.unavailable ||
        PassiveCaptureError.connection ||
        PassiveCaptureError.providerUnavailable ||
        PassiveCaptureError.micBusy =>
          true,
        _ => false,
      };

  String _statusWords(PassiveCaptureController capture) {
    final status = capture.status;
    return switch (status.phase) {
      PassiveCapturePhase.connecting => 'Connecting…',
      PassiveCapturePhase.listening => !capture.previewEnabled
          ? 'Microphone on. This machine doesn\'t suggest notes.'
          : capture.providerConnected
              ? 'Microphone on. Gemini is listening.'
              : 'Microphone on. Waiting for sound.',
      PassiveCapturePhase.stopping => 'Turning the microphone off…',
      PassiveCapturePhase.cleanupBlocked =>
        'Nothing is sent any more, but the microphone may still be on. Close Snippet to turn it off.',
      PassiveCapturePhase.idle => switch (status.error) {
          PassiveCaptureError.permission =>
            'Microphone access is off. Allow it in system settings.',
          PassiveCaptureError.unavailable =>
            'Listening was turned off on this machine.',
          PassiveCaptureError.connection =>
            'Lost the connection to this machine. Try again.',
          PassiveCaptureError.ended => 'This machine stopped listening.',
          PassiveCaptureError.providerUnavailable =>
            'Gemini isn\'t answering. Check this machine\'s Gemini key.',
          PassiveCaptureError.budgetReached =>
            'Stopped at the time limit for Gemini. You can start again.',
          PassiveCaptureError.timeLimit =>
            'Stopped at the time limit. You can start again.',
          PassiveCaptureError.micBusy =>
            'The microphone is still turning off. Try again in a moment.',
          PassiveCaptureError.listeningElsewhere =>
            'Another device is listening. Stop it there first.',
          PassiveCaptureError.left => 'Stopped when you left this page.',
          PassiveCaptureError.voiceNote => 'Stopped for your voice note.',
          null => _suggests
              ? 'Lead listens while this page is open and suggests notes. It never speaks.'
              : 'Lead listens while this page is open. It never speaks.',
        },
    };
  }
}

/// The row's second line: a small dot while the microphone is on, and the
/// failure colour when something needs doing.
class _StatusLine extends StatelessWidget {
  const _StatusLine(this.words, {this.live = false, this.failed = false});
  final String words;
  final bool live;
  final bool failed;

  @override
  Widget build(BuildContext context) {
    final color = failed ? AppColors.fault : AppColors.fg3;
    final style = SettingsChromeScope.flat(context)
        ? sans(13, height: 19 / 13, color: color)
        : Grouped.subStyle(failed ? color : null);
    return Semantics(
      liveRegion: true,
      child: Text.rich(
        TextSpan(children: [
          if (live)
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: Padding(
                padding: const EdgeInsets.only(right: 6),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                      color: AppColors.ok, shape: BoxShape.circle),
                  child: const SizedBox.square(dimension: 6),
                ),
              ),
            ),
          TextSpan(text: words),
        ]),
        style: style,
      ),
    );
  }
}
