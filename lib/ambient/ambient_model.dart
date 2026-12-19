import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../api.dart';
import '../models.dart';
import '../swr.dart';
import '../theme.dart';
import 'controller.dart';
import 'status.dart';

Color ambientModeColor(String mode) =>
    mode == 'active' ? AppColors.accent : AppColors.ok;

Color ambientStateColor(AmbientSettings? s, AmbientStatus st) {
  if (s != null && s.enabled && st.error != null) return AppColors.danger;
  return ambientModeColor(s?.shownMode ?? 'passive');
}

String ambientStatusText({
  required AmbientSettings? settings,
  required AmbientStatus status,
  required AmbientStateEvent? event,
  bool elsewhere = false,
  bool busy = false,
  bool? liveOverride,
}) {
  if (kIsWeb) return 'Unavailable in browser';
  if (elsewhere) {
    return 'On ${settings?.listeningDevice ?? 'another device'}';
  }
  if (status.displaced) return 'Paused here';
  final live = liveOverride ?? ((settings?.enabled ?? false) && status.running);
  if (busy) return live ? 'Stopping…' : 'Starting…';
  if (!live) return 'Off';
  if (event != null) {
    if (event.sub == 'speaking') return 'Speaking';
    if (event.sub == 'thinking') return 'Thinking';
    if (event.mode == 'active') return 'In conversation';
  }
  if (status.assistantSpeaking) return 'Speaking';
  if (settings?.conversationOpen ?? false) return 'In conversation';
  if (status.speaking) return 'Hearing you';
  return 'Listening';
}

String ambientModeLabel(AmbientSettings? settings) {
  final m = settings?.shownMode.trim() ?? '';
  if (m.isEmpty) return 'Listening';
  if (m == 'active') return 'Active';
  if (m == 'passive') return 'Passive';
  return m[0].toUpperCase() + m.substring(1);
}

List<AmbientEvent> filterAmbientEvents(List<AmbientEvent> events) => events
    .where((e) =>
        e.status == 'done' &&
        e.kept &&
        e.text.trim().isNotEmpty &&
        !const {'media', 'noise', 'background', 'echo'}.contains(e.verdict))
    .toList();

class AmbientModel extends ChangeNotifier {
  AmbientModel(
    this.client, {
    AmbientControl? ambient,
    AmbientSettings? initialSettings,
  })  : ambient = ambient ?? AmbientController.instance,
        settings = initialSettings {
    this.ambient.addListener(_onAmbient);
    if (client != null) {
      load();
      _live = Revalidator(
          client: client!,
          on: (e) => e['kind'] == 'ambient_state' || e['kind'] == 'config',
          debounce: const Duration(seconds: 1),
          onRevalidate: ({required bool force}) => load());
    }
  }

  final DaemonClient? client;
  final AmbientControl ambient;
  AmbientSettings? settings;
  Revalidator? _live;
  bool _disposed = false;

  void _onAmbient() {
    if (!_disposed) notifyListeners();
  }

  AmbientStatus get status => ambient.status;
  bool get on => settings?.enabled ?? false;
  bool get listening => on && status.running;
  bool get liveOrRunning => (settings?.enabled ?? status.running) && status.running;

  Future<void> load() async {
    final c = client;
    if (c == null) return;
    try {
      settings = await c.getAmbientSettings();
      if (!_disposed) notifyListeners();
    } catch (_) {}
  }

  @override
  void dispose() {
    _disposed = true;
    _live?.dispose();
    ambient.removeListener(_onAmbient);
    super.dispose();
  }
}
