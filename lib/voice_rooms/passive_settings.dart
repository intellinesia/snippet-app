import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';

import '../ambient/hold.dart';
import '../api.dart';
import '../settings_form.dart';
import '../widgets.dart';
import 'passive_capture.dart';
import 'passive_native.dart';

Future<bool> _passivePermission(bool request) async {
  if (kIsWeb ||
      (defaultTargetPlatform != TargetPlatform.android &&
          defaultTargetPlatform != TargetPlatform.iOS)) {
    return true;
  }
  final status = request
      ? await Permission.microphone.request()
      : await Permission.microphone.status;
  return status.isGranted;
}

/// Temporary, foreground-only entry point for exercising passive live input.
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
  bool _checking = true;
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
      unawaited(_capture?.stop());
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
    try {
      if (kIsWeb || !passiveDaemonAddressAllowed(client.baseUrl)) return;
      final caps = await client.voiceRooms.capabilities();
      if (!mounted ||
          !identical(client, widget.client) ||
          !caps.supportsPassiveInput) {
        return;
      }
      final capture = widget.captureFactory(client);
      _sub = capture.statuses.listen((_) {
        if (mounted && identical(_capture, capture)) setState(() {});
      });
      setState(() => _capture = capture);
    } catch (_) {
      // Existing voice settings stay usable on old or unreachable daemons.
    } finally {
      if (mounted && identical(client, widget.client))
        setState(() => _checking = false);
    }
  }

  void _manualRecordingChanged() {
    if (AmbientHold.recording.value) {
      _consentEpoch++;
      unawaited(_capture?.stop());
    }
  }

  void _forget() {
    _consentEpoch++;
    unawaited(_sub?.cancel());
    _sub = null;
    unawaited(_capture?.dispose());
    _capture = null;
    _checking = true;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    // A decision left open when the app backgrounded isn't a new opt-in.
    if (!_foreground) {
      _consentEpoch++;
      unawaited(_capture?.stop());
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
        'Finish your voice note before starting passive listening.',
      );
      return;
    }
    _confirming = true;
    final consentEpoch = _consentEpoch;
    try {
      final approved = await confirmAction(
        context,
        title: 'Start passive microphone streaming?',
        body:
            'This sends nearby speech through your daemon to Google Gemini '
            'Live for processing. Make sure people nearby agree. Snippet does '
            'not save audio or a transcript. Lead never speaks. If preview is '
            'enabled, short proposed notes appear only on this screen, not in '
            'chat or on a desk. Stop or leave to clear them.',
        confirmLabel: 'Start listening',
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
                ? 'Microphone allowed. Tap Start listening when ready.'
                : 'Allow microphone access in system settings before trying again.',
          );
        }
        // System permission is not consent to stream. A fresh foreground
        // Start is necessary after the OS prompt, even on approval.
        return;
      }
      await capture.start(targetAgent: 'lead');
    } catch (_) {
      if (mounted && identical(_capture, capture) && _foreground) {
        toast(context, 'Could not check microphone access.');
      }
    } finally {
      _confirming = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final capture = _capture;
    if (capture == null) {
      if (_checking) {
        return const SettingsGroup(
          header: 'Live voice',
          children: [
            SettingsRow(
              label: 'Checking passive listening…',
              sub: 'Microphone off.',
            ),
          ],
        );
      }
      return const SettingsGroup(
        header: 'Live voice',
        children: [
          SettingsRow(
            label: 'Passive live listening unavailable',
            sub:
                'Requires a secure connection to a daemon with the Gemini '
                'Duplex experiment enabled. Active calls are not available.',
          ),
        ],
      );
    }
    final status = capture.status;
    final sub = switch (status.phase) {
      PassiveCapturePhase.connecting => 'Connecting to your Snippet daemon…',
      PassiveCapturePhase.listening =>
        !capture.previewEnabled
            ? 'Mic on. Nearby sound may be sent to Gemini Live. Lead stays silent.'
            : capture.providerConnected
            ? 'Mic on. Gemini connected. Lead stays silent.'
            : 'Mic on. Waiting for Gemini to connect when there’s sound.',
      PassiveCapturePhase.stopping => 'Stopping the microphone…',
      PassiveCapturePhase.cleanupBlocked =>
        'Streaming stopped. Microphone shutdown is not confirmed. Close Snippet if the mic indicator stays on.',
      PassiveCapturePhase.idle => switch (status.error) {
        PassiveCaptureError.permission =>
          'Allow microphone access in system settings, then retry.',
        PassiveCaptureError.unavailable => 'Passive input is not available.',
        PassiveCaptureError.connection => 'Could not connect or audio stopped.',
        PassiveCaptureError.ended => 'The daemon ended the passive session.',
        PassiveCaptureError.providerUnavailable =>
          'Gemini was unavailable. Check the daemon’s key and model access before trying again.',
        PassiveCaptureError.budgetReached =>
          'The listening budget was reached. The microphone is off.',
        PassiveCaptureError.micBusy =>
          'A previous microphone session has not finished stopping.',
        null =>
          'Sends microphone audio to Gemini Live while this screen is open.',
      },
    };
    return SettingsGroup(
      header: 'Live voice experiment',
      children: [
        SettingsRow(
          label: 'Lead passive listening',
          icon: 'mic',
          sub: sub,
          trailing:
              status.phase == PassiveCapturePhase.stopping ||
                  status.phase == PassiveCapturePhase.cleanupBlocked
              ? null
              : Btn(
                  switch (status.phase) {
                    PassiveCapturePhase.idle => 'Start listening',
                    PassiveCapturePhase.connecting => 'Cancel',
                    _ => 'Stop listening',
                  },
                  small: true,
                  variant: BtnVariant.secondary,
                  onTap: status.phase == PassiveCapturePhase.idle
                      ? _start
                      : () => unawaited(capture.stop()),
                ),
        ),
        if (status.phase == PassiveCapturePhase.listening)
          if (capture.previewEnabled) ...[
            const SettingsRow(
              label: 'Note preview',
              sub:
                  'Only the three latest suggestions are shown. Nothing goes to your desk. Stop clears this preview.',
            ),
            if (capture.proposals.isEmpty)
              const SettingsRow(
                label: 'No suggestions yet',
                sub:
                    'Try saying a specific, harmless plan without addressing Lead.',
              ),
            for (final note in capture.proposals.reversed)
              SettingsRow(label: 'Proposed note', sub: note),
          ] else
            const SettingsRow(
              label: 'Microphone test only',
              sub: 'Note preview is not enabled on this daemon.',
            ),
      ],
    );
  }
}
