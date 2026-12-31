import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'chat/message_items.dart' show relinkMessageItem;

/// A finished upload, an inline paste or a local file awaiting Retry.
class DraftAttachment {
  final String? itemId;
  final String? uploadRef;
  final bool attach;
  final Map<String, dynamic>? item;
  final String name;
  final bool isImage;
  final bool isAudio;
  final bool voiceNote;
  final bool failed;
  final String? localPath;
  final String? remotePath;
  final String? pastedText;
  const DraftAttachment({
    required this.name,
    this.itemId,
    bool? attach,
    this.item,
    this.uploadRef,
    this.isImage = false,
    this.isAudio = false,
    this.voiceNote = false,
    this.failed = false,
    this.localPath,
    this.remotePath,
    this.pastedText,
  }) : attach = attach ?? item == null;

  factory DraftAttachment.fromJson(Map<String, dynamic> j) => DraftAttachment(
        itemId: j['item_id'] as String?,
        attach: j['attach'] as bool?,
        item: j['item'] as Map<String, dynamic>?,
        uploadRef: j['ref'] as String?,
        name: j['name'] as String? ?? '',
        isImage: j['image'] == true,
        isAudio: j['audio'] == true,
        voiceNote: j['voice_note'] == true,
        failed: j['failed'] == true,
        localPath: j['local'] as String?,
        remotePath: j['remote'] as String?,
        pastedText: j['pasted'] as String?,
      );

  Map<String, dynamic> toJson() => {
        if (itemId != null) 'item_id': itemId,
        'attach': attach,
        if (item != null) 'item': item,
        if (uploadRef != null) 'ref': uploadRef,
        'name': name,
        if (isImage) 'image': true,
        if (isAudio) 'audio': true,
        if (voiceNote) 'voice_note': true,
        if (failed) 'failed': true,
        if (localPath != null) 'local': localPath,
        if (remotePath != null) 'remote': remotePath,
        if (pastedText != null) 'pasted': pastedText,
      };

  /// This attachment where the item [from] is now called [to].
  DraftAttachment renamed(String from, String to) {
    final item = this.item, note = item?['md'];
    return DraftAttachment(
      itemId: itemId == from ? to : itemId,
      attach: attach,
      item: item == null
          ? null
          : {
              ...item,
              if (item['id'] == from) 'id': to,
              if (note is String) 'md': relinkMessageItem(note, from, to),
            },
      uploadRef: uploadRef,
      name: name,
      isImage: isImage,
      isAudio: isAudio,
      voiceNote: voiceNote,
      failed: failed,
      localPath: localPath,
      remotePath: remotePath,
      pastedText: pastedText,
    );
  }

  /// Identity for change detection.
  String get id => itemId != null
      ? jsonEncode(toJson())
      : failed
          ? 'failed:$localPath'
          : remotePath ?? 'pasted:${pastedText.hashCode}:$name';
}

/// What a composer held but had not sent.
class Draft {
  final String text;
  final List<DraftAttachment> attachments;
  const Draft({this.text = '', this.attachments = const []});

  bool get isEmpty => text.trim().isEmpty && attachments.isEmpty;
}

String joinDraftText(String first, String then) =>
    [first, then].where((t) => t.trim().isNotEmpty).join('\n\n');

/// Unsent composer text and attachments, per session, kept on the device.
///
/// Switching sessions (or the app restarting) used to throw away whatever was
/// typed or attached. Drafts live in memory for synchronous reads — the chat
/// list marks the sessions that have one — and are written through to shared
/// preferences.
class Drafts extends ChangeNotifier {
  Drafts._();
  static final Drafts instance = Drafts._();

  static const _prefix = 'draft:';
  final Map<String, Draft> _drafts = {};
  final Map<String, Timer> _pending = {};

  /// A session's identity across machines: the daemon it lives on and its id.
  static String keyFor(String baseUrl, String sessionId) =>
      '$baseUrl|$sessionId';

  Future<void> init() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      for (final k in prefs.getKeys()) {
        if (k.startsWith(_attemptPrefix)) {
          final [String signature, String sendKey] =
              jsonDecode(prefs.getString(k)!) as List;
          _attempts[k.substring(_attemptPrefix.length)] = (signature, sendKey);
          continue;
        }
        if (!k.startsWith(_prefix)) continue;
        final d = _decode(prefs.getString(k));
        if (d != null && !d.isEmpty) _drafts[k.substring(_prefix.length)] = d;
      }
      notifyListeners();
    } catch (_) {}
  }

  static Draft? _decode(String? raw) {
    if (raw == null) return null;
    try {
      final j = jsonDecode(raw) as Map<String, dynamic>;
      return Draft(
        text: j['text'] as String? ?? '',
        attachments: [
          for (final a in (j['attachments'] as List? ?? const []))
            DraftAttachment.fromJson(a as Map<String, dynamic>),
        ],
      );
    } catch (_) {
      return null;
    }
  }

  Draft? of(String key) => _drafts[key];

  bool has(String key) => !(_drafts[key]?.isEmpty ?? true);

  /// Record [key]'s draft; an empty one clears it. The disk write is debounced
  /// unless [now].
  void save(String key, Draft draft, {bool now = false}) {
    final had = has(key);
    if (draft.isEmpty) {
      _drafts.remove(key);
    } else {
      _drafts[key] = draft;
    }
    if (had != has(key)) notifyListeners();
    _pending.remove(key)?.cancel();
    if (now) {
      unawaited(_write(key));
    } else {
      _pending[key] =
          Timer(const Duration(milliseconds: 400), () => _write(key));
    }
  }

  /// Add an attachment to [key]'s draft — an upload that finished after its
  /// composer had moved to another session.
  void addAttachment(String key, DraftAttachment a) {
    final d = _drafts[key] ?? const Draft();
    save(key, Draft(text: d.text, attachments: [...d.attachments, a]),
        now: true);
  }

  /// Puts back what a failed send took out of [key]'s composer, ahead of
  /// anything written there since.
  void putBack(String key, Draft sent) {
    final now = _drafts[key] ?? const Draft();
    save(
        key,
        Draft(
            text: joinDraftText(sent.text, now.text),
            attachments: [...sent.attachments, ...now.attachments]),
        now: true);
  }

  static const _attemptPrefix = 'draft-attempt:';
  final Map<String, (String, String)> _attempts = {};

  /// Remembers the send behind a draft that went back, so sending the same
  /// thing again after a restart cannot post it twice.
  void keepAttempt(String key, String signature, String sendKey) {
    _attempts[key] = (signature, sendKey);
    unawaited(SharedPreferences.getInstance().then((prefs) => prefs.setString(
        '$_attemptPrefix$key', jsonEncode([signature, sendKey]))));
  }

  /// The key an unsettled send of exactly [signature] already used.
  String? attempt(String key, String signature) {
    final held = _attempts[key];
    return held?.$1 == signature ? held!.$2 : null;
  }

  /// What [key]'s unsettled send held, as it was signed.
  String? attemptSignature(String key) => _attempts[key]?.$1;

  void settleAttempt(String key) {
    if (_attempts.remove(key) == null) return;
    unawaited(SharedPreferences.getInstance()
        .then((prefs) => prefs.remove('$_attemptPrefix$key')));
  }

  Future<void> _write(String key) async {
    _pending.remove(key);
    try {
      final prefs = await SharedPreferences.getInstance();
      final d = _drafts[key];
      if (d == null) {
        await prefs.remove('$_prefix$key');
      } else {
        await prefs.setString(
            '$_prefix$key',
            jsonEncode({
              'text': d.text,
              'attachments': [for (final a in d.attachments) a.toJson()],
            }));
      }
    } catch (_) {}
  }
}
