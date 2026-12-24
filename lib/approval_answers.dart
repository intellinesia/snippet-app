import 'dart:async';

import 'package:flutter/foundation.dart';

/// One answer on its way to a request, whichever place it was given in.
class ApprovalAnswer {
  ApprovalAnswer._(this._key, this.kind);

  final String _key;

  /// The decision as the service names it: `approve`, `approve_rule`,
  /// `approve_all` or `deny`.
  String kind;
  bool? _arrived;
  final _done = Completer<bool>();

  bool get sending => _arrived == null;
  bool get sent => _arrived == true;
  bool get failed => _arrived == false;
  bool get denied => kind == 'deny';

  /// Whether it arrived, once that is known.
  Future<bool> get arrived => _done.future;
}

/// What every desktop copy of an approval (chat, list, notification) shares,
/// so one request is answered once.
class ApprovalAnswers extends ChangeNotifier {
  ApprovalAnswers._();
  static final instance = ApprovalAnswers._();

  static const _kept = 200;
  final _by = <String, ApprovalAnswer>{};
  final _down = <String>{};

  static String? _keyOf(String? session, Object? request) =>
      session == null || session.isEmpty || request == null || request == ''
          ? null
          : '$session|$request';

  /// The answer given to [request], or null before there is one. An older
  /// service names no request, so its copies cannot be told apart.
  ApprovalAnswer? of(String? session, Object? request) =>
      _by[_keyOf(session, request)];

  /// Null when the request already has an answer under way or delivered.
  ApprovalAnswer? start(String session, Object request, String kind) {
    final key = _keyOf(session, request);
    if (key == null) return null;
    final now = _by.remove(key);
    if (now != null && !now.failed) {
      _by[key] = now;
      return null;
    }
    final answer = _by[key] = ApprovalAnswer._(key, kind);
    if (_by.length > _kept) _by.remove(_by.keys.first);
    notifyListeners();
    return answer;
  }

  /// [kind] is what the service recorded, when that is known.
  void finish(ApprovalAnswer answer, {required bool arrived, String? kind}) {
    if (!answer.sending) return;
    answer._arrived = arrived;
    if (kind != null) answer.kind = kind;
    answer._done.complete(arrived);
    notifyListeners();
  }

  /// Nobody is waiting to hear about [answer] any more.
  void drop(ApprovalAnswer answer) {
    if (!answer.sending) return;
    answer._arrived = false;
    answer._done.complete(false);
    if (identical(_by[answer._key], answer)) _by.remove(answer._key);
    // Called from dispose, when nothing may rebuild.
    scheduleMicrotask(notifyListeners);
  }

  bool offline(String? url) => _down.contains(url);

  void setOffline(String url, bool offline) {
    if (offline ? _down.add(url) : _down.remove(url)) notifyListeners();
  }

  @visibleForTesting
  void reset() {
    _by.clear();
    _down.clear();
  }
}
