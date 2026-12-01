/// Reader for the daemon's XML envelopes; mirrors src/envelope.rs.
library;

String unescapeXml(String s) => s
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&quot;', '"')
    .replaceAll('&amp;', '&');

final _kindPattern = RegExp(r'^<([a-z][a-z0-9_]*)(?=[\s>/])');

String? envelopeKind(String text) =>
    _kindPattern.firstMatch(text.trimLeft())?.group(1);

String? _openTag(String text) {
  if (envelopeKind(text) == null) return null;
  final start = text.trimLeft();
  final end = start.indexOf('>');
  return end < 0 ? null : start.substring(0, end);
}

Map<String, String> _parseAttrs(String tag) => {
      for (final m in RegExp(r'([A-Za-z_][\w-]*)="([^"]*)"').allMatches(tag))
        m.group(1)!: unescapeXml(m.group(2)!),
    };

Map<String, String> envelopeAttrs(String text) {
  final tag = _openTag(text);
  return tag == null ? const {} : _parseAttrs(tag);
}

String? envelopeAttr(String text, String name) => envelopeAttrs(text)[name];

String _inner(String text) {
  final tag = _openTag(text);
  if (tag == null) return text;
  final start = text.trimLeft();
  return start.substring(tag.length + 1);
}

Match? _childOpen(String inner, String name) =>
    RegExp('<$name(?=[\\s>])[^>]*>').firstMatch(inner);

String? envelopeChild(String text, String name) {
  final inner = _inner(text);
  final open = _childOpen(inner, name);
  if (open == null) return null;
  final end = inner.indexOf('</$name>', open.end);
  if (end < 0) return null;
  return unescapeXml(
    inner.substring(open.end, end).replaceAll(RegExp(r'^\n+|\n+$'), ''),
  );
}

Map<String, String> envelopeChildAttrs(String text, String name) {
  final open = _childOpen(_inner(text), name);
  return open == null ? const {} : _parseAttrs(open.group(0)!);
}

/// An attribute of the opening tag, else the text of a child of that name.
String envelopeField(String text, String name) =>
    (envelopeAttr(text, name) ?? envelopeChild(text, name) ?? '').trim();

/// The free text of an envelope: its body, note or text child.
String envelopeBody(String text) {
  for (final name in const ['body', 'note', 'text']) {
    final c = envelopeChild(text, name);
    if (c != null) return c.trim();
  }
  return '';
}

// Harness transport envelopes are inputs to an agent, not chat prose. They are
// strict lowercase XML tags; ordinary text that merely contains angle brackets
// is left alone.
const _harnessEnvelopeTags = {
  'agent_reply',
  'ambient_context_alert',
  'available_skills',
  'coordination_assignment',
  'coordination_board_message',
  'coordination_reply',
  'desk_events',
  'direct_message',
  'group_added',
  'group_message',
  'lane_report',
  'lead_task',
  'mission_task_report',
  'owed_reply',
  'parent_message',
  'progress_nudge',
  'recurring_run_report',
  'review_findings',
  'review_request',
  'system-reminder',
  'system_info',
  'task_ledger',
  'task_offer',
  'user_message_mid_turn',
  'wake',
  'watch',
};

final _xmlOpenTag = RegExp(
    r'<([a-z][a-z0-9_-]*)(?=[\s>/])((?:[^>"\x27/]|/(?!>)|"[^"]*"|\x27[^\x27]*\x27)*)(/?)>');

int? _xmlEnvelopeEnd(String text, Match open) {
  if (open.group(3) == '/') return open.end;
  final tag = open.group(1)!;
  final closeTag = '</$tag>';
  var depth = 1;
  var pos = open.end;
  while (pos < text.length) {
    final nextClose = text.indexOf(closeTag, pos);
    if (nextClose < 0) return null;
    Match? nested;
    for (final m in _xmlOpenTag.allMatches(text, pos)) {
      if (m.start >= nextClose) break;
      if (m.group(1) == tag) {
        nested = m;
        break;
      }
    }
    if (nested != null) {
      if (nested.group(3) != '/') depth++;
      pos = nested.end;
      continue;
    }
    depth--;
    pos = nextClose + closeTag.length;
    if (depth == 0) return pos;
  }
  return null;
}

/// Remove complete harness transport envelopes while preserving real prose
/// around them. Unknown or unclosed XML-like text stays untouched, so quoting
/// markup or discussing an envelope in prose does not make a message vanish.
String stripHarnessEnvelopes(String input) {
  if (!input.contains('<')) return input;
  final spans = <(int, int)>[];
  var scan = 0;
  while (scan < input.length) {
    final matches = _xmlOpenTag.allMatches(input, scan);
    if (matches.isEmpty) break;
    final open = matches.first;
    final tag = open.group(1)!;
    if (_harnessEnvelopeTags.contains(tag)) {
      final end = _xmlEnvelopeEnd(input, open);
      if (end != null) {
        spans.add((open.start, end));
        scan = end;
        continue;
      }
    }
    scan = open.end;
  }
  if (spans.isEmpty) return input;

  final parts = <String?>[];
  var pos = 0;
  for (final (start, end) in spans) {
    parts
      ..add(input.substring(pos, start))
      ..add(null);
    pos = end;
  }
  parts.add(input.substring(pos));

  final out = StringBuffer();
  var afterRemoval = false;
  for (final part in parts) {
    if (part == null) {
      afterRemoval = true;
      continue;
    }
    var chunk = part;
    final text = out.toString();
    if (afterRemoval &&
        text.isNotEmpty &&
        RegExp(r'\s$').hasMatch(text) &&
        RegExp(r'^\s').hasMatch(chunk)) {
      final lead = RegExp(r'^\s+').firstMatch(chunk)!.group(0)!;
      final boundary = lead.contains('\n\n')
          ? '\n\n'
          : lead.contains('\n')
              ? '\n'
              : '';
      chunk = boundary + chunk.substring(lead.length);
    } else if (afterRemoval &&
        text.isNotEmpty &&
        chunk.isNotEmpty &&
        !RegExp(r'\s$').hasMatch(text) &&
        !RegExp(r'^\s').hasMatch(chunk)) {
      out.write(' ');
    }
    out.write(chunk);
    afterRemoval = false;
  }
  return out
      .toString()
      .replaceAll(RegExp(r'[ \t]+\n'), '\n')
      .replaceAll(RegExp(r'\n[ \t]+'), '\n')
      .replaceAll(RegExp(r'\n{3,}'), '\n\n')
      .trim();
}

bool isHarnessEnvelopeOnly(String text) =>
    text.trim().isNotEmpty && stripHarnessEnvelopes(text).isEmpty;
