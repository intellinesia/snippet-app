String redactToken(String text) =>
    text.replaceAll(RegExp(r'token=[^&\s,)\]]+'), 'token=…');

final _offline = RegExp(
    r'(ClientException|SocketException|TimeoutException|HandshakeException)\b');
final _refused = RegExp(
    r'^(?:(.+?): )?(?:Exception: )?Failed to (.+?) \(HTTP (\d+)\)(?:: (.*))?$',
    dotAll: true);

/// What failed and what to do about it, for an error worded for developers.
/// Null when [raw] is already plain.
({String what, String next})? plainError(String raw) {
  final offline = _offline.firstMatch(raw);
  if (offline != null) {
    final before =
        raw.substring(0, offline.start).replaceFirst(RegExp(r'[\s:]+$'), '');
    return (
      what: before.isEmpty ? "Couldn't reach this machine" : _couldnt(before),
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
  if (raw.startsWith('Exception: ')) {
    final said = _sentence(raw.substring('Exception: '.length));
    return (what: '', next: said ?? 'Something went wrong. Try again.');
  }
  return null;
}

/// [plainError] as one line, or [raw] when it is already plain.
String plainErrorText(String raw) => switch (plainError(raw)) {
      null => raw,
      (what: '', :final next) => next,
      (:final what, :final next) => '$what. $next',
    };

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
