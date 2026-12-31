import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'canvas_models.dart';

/// A question mark that ends a sentence, so a link with a query is not one.
bool readsAsQuestion(String text) =>
    RegExp(r'''\?["')\]]*(\s|$)''').hasMatch(text);

/// What a desktop pin shows. Only [needsYou] is amber.
enum CanvasPinLook { comment, question, answered, needsYou }

/// Whose turn it is on a pin.
class CanvasThread {
  CanvasThread(this.pin, {bool? asks})
      : asks = asks ?? readsAsQuestion(pin.text);
  final CanvasPin pin;
  final bool asks;

  late final List<CanvasComment> messages = pin.comments.isNotEmpty
      ? pin.comments
      : [
          CanvasComment(
              kind: pin.author.isEmpty || pin.author == 'You'
                  ? 'user'
                  : 'agent',
              author: pin.author.isEmpty ? 'You' : pin.author,
              text: pin.text,
              id: pin.id,
              meta: pin.meta,
              at: pin.createdAt),
          // A service without threads keeps one reply and not who wrote it.
          if (pin.reply?.trim() case final String reply when reply.isNotEmpty)
            reply.startsWith('You: ')
                ? CanvasComment(kind: 'user', author: 'You', text: reply)
                : CanvasComment(kind: 'agent', author: 'Agent', text: reply),
        ];

  CanvasComment get opener => messages.first;
  CanvasComment get last => messages.last;
  bool get mine => opener.byUser;

  bool get needsYou {
    final turn = messages.lastWhere((m) => m.byUser || m.byAgent,
        orElse: () => opener);
    return !pin.isResolved &&
        asks &&
        opener.byAgent &&
        turn.byAgent &&
        (identical(turn, opener) || readsAsQuestion(turn.text));
  }

  bool get answeredByYou => opener.byAgent && asks && last.byUser;
  bool get waiting => !pin.isResolved && mine && asks && last.byUser;
  bool get answered => mine && asks && !last.byUser;

  /// One line that says where the thread stands.
  String get state => pin.isResolved
      ? 'Resolved'
      : needsYou
          ? 'Needs your answer'
          : answeredByYou
              ? 'Answered'
              : waiting
                  ? 'Waiting for an answer'
                  : answered
                      ? '${last.author} answered'
                      : messages.length > 1 && !last.byUser
                          ? '${last.author} replied'
                          : mine
                              ? 'Your comment'
                              : '${opener.author} ${asks ? 'asked' : 'commented'}';
}

/// What this device remembers about a canvas's pins: how much of each thread
/// was read, and where the Comment or Question switch overruled the words.
class CanvasPinMemory {
  CanvasPinMemory(this.canvasId);
  final String canvasId;

  Map<String, int>? _read;
  Map<String, bool> _asks = {};

  String get _key => 'canvas_pins.$canvasId';

  Future<void> load() async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(_key);
      if (raw == null) return;
      final d = jsonDecode(raw) as Map;
      _read = (d['read'] as Map).cast<String, int>();
      _asks = (d['asks'] as Map).cast<String, bool>();
    } catch (_) {}
  }

  Future<void> _save() async {
    try {
      await (await SharedPreferences.getInstance())
          .setString(_key, jsonEncode({'read': _read, 'asks': _asks}));
    } catch (_) {}
  }

  CanvasThread thread(CanvasPin pin) => CanvasThread(pin, asks: _asks[pin.id]);

  /// Everything there on a first visit counts as read.
  void settle(List<CanvasPin> pins) {
    final read = _read;
    final ids = {for (final p in pins) p.id};
    if (read == null) {
      _read = {for (final p in pins) p.id: thread(p).messages.length};
    } else if (read.keys.every(ids.contains) &&
        _asks.keys.every(ids.contains)) {
      return;
    } else {
      read.removeWhere((id, _) => !ids.contains(id));
      _asks.removeWhere((id, _) => !ids.contains(id));
    }
    _save();
  }

  void markRead(CanvasThread t) {
    final read = _read;
    if (read == null || read[t.pin.id] == t.messages.length) return;
    read[t.pin.id] = t.messages.length;
    _save();
  }

  void setAsks(CanvasPin pin, bool asks) {
    if (asks == readsAsQuestion(pin.text)) {
      if (_asks.remove(pin.id) == null) return;
    } else {
      _asks[pin.id] = asks;
    }
    _save();
  }

  CanvasPinLook look(CanvasThread t) {
    if (t.needsYou) return CanvasPinLook.needsYou;
    if (!t.asks) return CanvasPinLook.comment;
    final read = _read;
    return read != null &&
            t.answered &&
            t.messages.length > (read[t.pin.id] ?? 1)
        ? CanvasPinLook.answered
        : CanvasPinLook.question;
  }
}
