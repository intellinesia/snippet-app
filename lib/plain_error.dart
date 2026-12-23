import 'platform.dart';

final _credential = RegExp(
    r'''((?:token|secret|password|api_?key|signature)(?:=|%3D|"\s*:\s*"))[^&\s,)\]}"']+''',
    caseSensitive: false);
final _bearer = RegExp(r'\b(Bearer )\S+', caseSensitive: false);
final _userInfo = RegExp(r'(://)[^/\s@]+@');

/// [text] without any credential in it. Every error passes through this on its
/// way to the screen or the clipboard, whatever kind it is.
String redactToken(String text) => text
    .replaceAllMapped(_credential, (m) => '${m[1]}…')
    .replaceAllMapped(_bearer, (m) => '${m[1]}…')
    .replaceAllMapped(_userInfo, (m) => '${m[1]}…@');

final _offline = RegExp(
    r'(ClientException|SocketException|TimeoutException|HandshakeException|WebSocketException|HttpException(?!: HTTP \d))\b');
final _technical = RegExp(r'\b\w+(?:Exception|Error)\s*[:(]');
final _said = RegExp(r'^(?:(.+?): )?Exception: (.*)$', dotAll: true);
final _refused = RegExp(
    r'^(?:(.+?): )?(?:Exception: )?Failed to (.+?) \(HTTP (\d+)\)(?:: (.*))?$',
    dotAll: true);

/// An error whose text was written for the person using the app.
abstract interface class PlainlySaid {}

/// The app refusing something, in its own words.
class SaidError extends StateError implements PlainlySaid {
  SaidError(super.message);
  @override
  String toString() => message;
}

/// The text of a caught error. One this file has no words for is marked as
/// unknown, so [plainError] says so instead of showing it as a message.
String thrownText(Object e) {
  final raw = '$e';
  if (kMobile || plainError(raw) != null) return raw;
  final said = (e is String || e is PlainlySaid) && _sentence(raw) != null;
  return said ? raw : 'UnknownError: $raw';
}

/// What failed and what to do about it, for an error worded for developers.
/// Null when [raw] is already plain.
({String what, String next})? plainError(String raw) {
  raw = redactToken(raw);
  final offline = _offline.firstMatch(raw);
  if (offline != null) {
    return (
      what: _before(raw, offline) ?? "Couldn't reach this machine",
      next: 'Check the connection and try again.'
    );
  }
  final refused = _refused.firstMatch(raw.trim());
  if (refused != null) {
    final before = refused[1];
    final action = refused[2]!.replaceFirst(RegExp('^list '), 'load ');
    return (
      what: before == null ? "Couldn't $action" : _couldnt(before),
      next: int.parse(refused[3]!) < 500
          ? _sentence(refused[4]) ?? 'Try again.'
          : 'Try again.'
    );
  }
  final thrown = _said.firstMatch(raw);
  if (thrown != null) {
    final before = thrown[1];
    final said = _sentence(thrown[2]);
    return before == null
        ? (what: '', next: said ?? 'Something went wrong. Try again.')
        : (what: _couldnt(before), next: said ?? 'Try again.');
  }
  final technical = _technical.firstMatch(raw);
  if (technical != null) {
    return (
      what: _before(raw, technical) ?? 'Something went wrong',
      next: 'Try again.'
    );
  }
  return null;
}

/// What the app itself said ahead of the technical part, if anything.
String? _before(String raw, Match technical) {
  final said =
      raw.substring(0, technical.start).replaceFirst(RegExp(r'[\s:]+$'), '');
  return said.isEmpty ? null : _couldnt(said);
}

/// [plainError] as one line, or [raw] without credentials when it is already
/// plain.
String plainErrorText(String raw) => switch (plainError(raw)) {
      null => redactToken(raw),
      (what: '', :final next) => next,
      (:final what, :final next) => '$what. $next',
    };

/// [raw] as this platform shows an error: plain on desktop, and without
/// credentials on both.
String shownError(String raw) => kMobile ? redactToken(raw) : plainErrorText(raw);

String _couldnt(String text) =>
    text.replaceFirst(RegExp('^Could not '), "Couldn't ");

/// The daemon's reason when it reads as a sentence, not as data or a page.
String? _sentence(String? detail) {
  final text = detail?.trim() ?? '';
  if (text.isEmpty ||
      text.length > 200 ||
      RegExp(r'[{}<>\n]|^HTTP \d+$').hasMatch(text)) {
    return null;
  }
  final start = RegExp(r"^[a-z]+[ ,']").hasMatch(text)
      ? text[0].toUpperCase() + text.substring(1)
      : text;
  return RegExp(r'[.!?]$').hasMatch(start) ? start : '$start.';
}
