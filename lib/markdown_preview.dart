import 'package:flutter/painting.dart';

import 'chat/attachment_model.dart';
import 'chat/item_reader.dart' show messageItemTitle;
import 'chat/message_items.dart'
    show storedMessageItems, visibleMessageWords;
import 'theme.dart';

final _fence = RegExp(r'```[^\n]*\n?');
final _link = RegExp(r'!?\[([^\]]*)\]\([^)]*\)');
// A link cut off by a preview limit: `[label](https://gith...`.
final _cutLink = RegExp(r'!?\[([^\]]*)\]\([^)]*$');
final _heading = RegExp(r'^\s{0,3}#{1,6}\s+', multiLine: true);
final _bullet = RegExp(r'^\s*(?:[-*+]|\d+\.)\s+', multiLine: true);
final _inlineBullet = RegExp(r'([:;.!?])\s+(?:[-*+]|\d+\.)\s+(?=\S)');
final _quote = RegExp(r'^\s*>\s?', multiLine: true);
final _emph = RegExp(r'(\*\*|__|~~|`)');
final _ws = RegExp(r'\s+');

final _attach =
    RegExp(r'\[attached (image|file)(?: —[^\]]*?)?:\s*([^\]\s]+)\]');
final _attachCut = RegExp(r'\[attached (image|file)\b[^\]]*$');
final _transcript = RegExp(r'\[Audio transcript for [^\]\r\n]+\]\r?\n?');
final _noTranscript = RegExp(r'\[Audio transcription unavailable:[^\]]*\]');
// A transcript marker cut off by a preview limit: `[Audio transcript for /ho`.
final _transcriptCut = RegExp(r'\[Audio transcri[^\]]*$');
final _audioExt = RegExp(r'\.(m4a|mp3|wav|ogg|oga|opus|aac|flac|amr|3gp)$',
    caseSensitive: false);

String _count(int n, String one, String many) => n == 1 ? one : '$n $many';

/// A message as one line: its words, or what came with it when there are none.
String messageLine(String body, {Object? attachments, Object? meta}) {
  final said = describeAttachments(body, field: attachments).trim();
  if (said.isNotEmpty || meta == null) return said;
  return [
    for (final item in storedMessageItems(meta))
      if (item.attach) messageItemTitle(item)
  ].join(', ');
}

/// Daemon attachment and transcript markers as short labels
/// ("Voice note · …", "Photo", "File report.pdf"). With [labels] false the
/// markers are dropped and the labels only stand in for an empty text.
/// [field] is the message's `attachments` field; markers stand in without it.
String describeAttachments(String raw, {bool labels = true, Object? field}) {
  raw = visibleMessageWords(raw);
  final listed = MessageAttachment.listFrom(field);
  if (listed.isEmpty &&
      !raw.contains('[attached ') &&
      !raw.contains('[Audio transcri')) {
    return raw;
  }
  final items = listed.isNotEmpty ? listed : parseAttachmentMarkers(raw);
  bool audio(MessageAttachment a) =>
      a.isAudio || (!a.isImage && _audioExt.hasMatch(a.path));
  var images = items.where((a) => a.isImage).length;
  final voice = items.where((a) => a.voiceNote && audio(a)).length;
  var filesWithAudio = items.where((a) => !a.voiceNote && audio(a)).length;
  final files = [
    for (final a in items)
      if (!a.isImage && !audio(a)) a.name,
  ];
  // A marker cut off by a preview limit; the field already lists it.
  final cut = listed.isEmpty ? _attachCut.firstMatch(raw) : null;
  if (cut != null) {
    if (cut[1] == 'image') {
      images++;
    } else {
      files.add('');
    }
  }
  final hasTranscript =
      _transcript.hasMatch(raw) || _transcriptCut.hasMatch(raw);
  if (voice + filesWithAudio == 0 && (hasTranscript || _noTranscript.hasMatch(raw))) {
    filesWithAudio = 1;
  }
  final text = raw
      .replaceAll(_attach, '')
      .replaceAll(_attachCut, '')
      .replaceAll(_transcript, '')
      .replaceAll(_transcriptCut, '')
      .replaceAll(_noTranscript, '')
      .trim();
  final parts = [
    if (voice > 0) _count(voice, 'Voice note', 'voice notes'),
    if (filesWithAudio > 0) _count(filesWithAudio, 'Audio', 'audio files'),
    if (images > 0) _count(images, 'Photo', 'photos'),
    if (files.length == 1) 'File ${files.first}'.trim(),
    if (files.length > 1) '${files.length} files',
  ];
  final label = parts.join(', ');
  if (text.isEmpty) return label;
  if (!labels || label.isEmpty) return text;
  return '$label · $text';
}

/// One line of text from markdown: block syntax goes, inline marks stay.
final _tableRule = RegExp(
    r'^[ \t]*\|?[ \t]*:?-{2,}:?[ \t]*(\|[ \t]*:?-{2,}:?[ \t]*)*\|?[ \t]*$',
    multiLine: true);
final _tableRow = RegExp(r'^[ \t]*\|(.*)\|[ \t]*$', multiLine: true);

/// A Markdown table as words: its separator row goes, and each row reads as
/// its cells with a dot between them, so no pipes or dashes show.
String unTable(String raw) => raw.replaceAll(_tableRule, '').replaceAllMapped(
    _tableRow,
    (m) => m[1]!
        .split('|')
        .map((c) => c.trim())
        .where((c) => c.isNotEmpty)
        .join(' · '));

String flattenMarkdown(String raw) => unTable(describeAttachments(raw))
    .replaceAll(_fence, '')
    .replaceAllMapped(_link, (m) => m[1] ?? '')
    .replaceAllMapped(_cutLink, (m) => m[1] ?? '')
    .replaceAll(_heading, '')
    .replaceAll(_bullet, '')
    .replaceAll(_quote, '')
    .split('\n')
    .map((l) => l.replaceAll(_ws, ' ').trim())
    .where((l) => l.isNotEmpty)
    .join(' · ')
    .replaceAll(': · ', ': ')
    // A body already collapsed to one line still carries `: - item`.
    .replaceAllMapped(_inlineBullet, (m) => '${m[1]} ');

String plainPreview(String raw) => flattenMarkdown(raw).replaceAll(_emph, '');

// [ \t] not \s: these keep the blank lines between paragraphs.
final _unordered = RegExp(r'^[ \t]*[-*+][ \t]+', multiLine: true);
final _rule =
    RegExp(r'^[ \t]*([-*_])(?:[ \t]*\1){2,}[ \t]*$', multiLine: true);
final _lineHeading = RegExp(r'^[ \t]{0,3}#{1,6}[ \t]+', multiLine: true);
final _lineQuote = RegExp(r'^[ \t]*>[ \t]?', multiLine: true);

/// Markdown as plain text that keeps its line breaks, for an expanded
/// notification: list items become bullets and every mark goes.
String plainMultilineMarkdown(String raw) {
  final text = unTable(describeAttachments(raw))
      .replaceAll(_fence, '')
      .replaceAll(_rule, '')
      .replaceAllMapped(_link, (m) => m[1] ?? '')
      .replaceAllMapped(_cutLink, (m) => m[1] ?? '')
      .replaceAll(_lineHeading, '')
      .replaceAll(_unordered, '• ')
      .replaceAll(_lineQuote, '')
      .replaceAllMapped(_inline,
          (m) => [for (var i = 1; i <= 6; i++) m[i]].nonNulls.first);
  final lines = <String>[];
  for (final l in text.split('\n')) {
    final line = l.replaceAll(_ws, ' ').trim();
    if (line.isEmpty && (lines.isEmpty || lines.last.isEmpty)) continue;
    lines.add(line);
  }
  while (lines.isNotEmpty && lines.last.isEmpty) {
    lines.removeLast();
  }
  return lines.join('\n');
}

/// [plainMultilineMarkdown] on one line, for a collapsed notification.
String plainOneLineMarkdown(String raw) => plainMultilineMarkdown(raw)
    .split('\n')
    .map((l) => l.startsWith('\u2022 ') ? l.substring(2) : l)
    .where((l) => l.isNotEmpty)
    .join(' \u00b7 ')
    .replaceAll(': \u00b7 ', ': ');

final _inline = RegExp(
  r'`([^`]+)`'
  r'|\*\*(.+?)\*\*'
  r'|__(.+?)__'
  r'|~~(.+?)~~'
  r'|(?<![\w*])\*(?![\s*])(.+?)(?<![\s*])\*(?![\w*])'
  r'|(?<![\w_])_(?![\s_])(.+?)(?<![\s_])_(?![\w_])',
);

/// Inline markdown in a one-line preview as styled spans; block syntax is
/// flattened first.
TextSpan markdownPreviewSpan(String raw, TextStyle base) =>
    TextSpan(style: base, children: _spans(flattenMarkdown(raw), base));

List<InlineSpan> _spans(String text, TextStyle style) {
  final out = <InlineSpan>[];
  var at = 0;
  for (final m in _inline.allMatches(text)) {
    if (m.start > at) out.add(TextSpan(text: text.substring(at, m.start)));
    if (m[1] != null) {
      out.add(TextSpan(
          text: m[1],
          style: TextStyle(
            fontFamily: monoFamily,
            fontFamilyFallback: const ['SnippetCode', 'monospace'],
            fontSize: (style.fontSize ?? 13) * 0.92,
            letterSpacing: 0,
          )));
    } else {
      final inner = m[2] ?? m[3] ?? m[4] ?? m[5] ?? m[6] ?? '';
      final TextStyle s = m[2] != null || m[3] != null
          ? TextStyle(fontWeight: weightFor(W.strong))
          : m[4] != null
              ? const TextStyle(decoration: TextDecoration.lineThrough)
              : const TextStyle(fontStyle: FontStyle.italic);
      out.add(TextSpan(style: s, children: _spans(inner, style.merge(s))));
    }
    at = m.end;
  }
  if (at < text.length) out.add(TextSpan(text: text.substring(at)));
  return out;
}
