import 'dart:convert';
import 'dart:math';

import 'package:shared_preferences/shared_preferences.dart';

import '../../chat/attachment_model.dart';
import '../../drafts.dart';

/// Save before dispatch so a lost response can be retried after restart.
class TaskNoteAttempt {
  TaskNoteAttempt(String draftKey) : _slot = 'task-note-attempt:$draftKey';
  final String _slot;

  Map<String, dynamic>? _read(SharedPreferences prefs) {
    final raw = prefs.getString(_slot);
    return raw == null ? null : jsonDecode(raw) as Map<String, dynamic>;
  }

  Future<String?> recipient(Draft draft) async {
    final saved = _read(await SharedPreferences.getInstance());
    if (saved == null || saved['draft'] != _snapshot(draft)) return null;
    return saved['to'] as String?;
  }

  String _snapshot(Draft draft) => jsonEncode([
        draft.text,
        for (final item in draft.attachments) item.toJson(),
      ]);

  Future<String> begin(Draft draft, String? to, String body,
      List<MessageAttachment> items) async {
    final prefs = await SharedPreferences.getInstance();
    final saved = _read(prefs);
    final request =
        jsonEncode([body, to, for (final item in items) item.toSend()]);
    final random = Random.secure();
    final key = saved?['request'] == request
        ? saved!['key'] as String
        : 'task-${base64Url.encode(List.generate(18, (_) => random.nextInt(256)))}';
    final ok = await prefs.setString(
        _slot,
        jsonEncode({
          'key': key,
          'request': request,
          'to': to,
          'draft': _snapshot(draft),
        }));
    if (!ok) throw StateError('Could not save the task note for retry');
    return key;
  }

  Future<void> accepted(String key) async {
    final prefs = await SharedPreferences.getInstance();
    if (_read(prefs)?['key'] == key) await prefs.remove(_slot);
  }
}
