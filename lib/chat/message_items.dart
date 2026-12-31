import 'dart:convert';

import 'package:flutter/widgets.dart' show StringCharacters;
import 'package:markdown/markdown.dart' as md;

import '../canvas/canvas_link.dart';

const maxMessageItems = 8;
const maxMessageNoteBytes = 32 * 1024;
const _fields = {'id', 'ref', 'md', 'title', 'attach', 'kind', 'size', 'extra'};
final _id = RegExp(r'^[a-z0-9_-]{1,32}$');
final _upload = RegExp(r'^upload:[^\s/]+$');

/// A stored file: where the app previews it, and the name a message uses.
typedef MessageUpload = ({String path, String? ref});

/// Whether [ref] is an upload the service named, never a file path.
bool isUploadRef(String ref) => _upload.hasMatch(ref);

class MessageItem {
  const MessageItem({
    required this.id,
    this.ref,
    this.md,
    this.title,
    this.attach = false,
    this.kind,
    this.size,
    this.extra,
  });

  final String id;
  final String? ref;
  final String? md;
  final String? title;
  final bool attach;
  final String? kind;
  final int? size;
  final Map<String, String>? extra;

  factory MessageItem.fromJson(Object? raw) => MessageItem._parse(raw, false);

  factory MessageItem._parse(Object? raw, bool stored) {
    // The stored shape is the service's to extend; only a send is exact.
    if (raw is! Map ||
        !stored && raw.keys.any((key) => !_fields.contains(key))) {
      throw const FormatException('invalid_item');
    }
    T? read<T>(String field) {
      if (!raw.containsKey(field)) return null;
      final value = raw[field];
      if (value is! T) throw FormatException('invalid_$field');
      return value;
    }

    final attributes = read<Map>('extra');
    final extra = <String, String>{};
    if (attributes != null) {
      for (final entry in attributes.entries) {
        final key = entry.key;
        final value = entry.value;
        if (key is! String || value is! String) {
          throw const FormatException('invalid_extra');
        }
        extra[key] = value;
      }
    }
    return MessageItem(
      id: read<String>('id') ?? '',
      ref: read<String>('ref'),
      md: read<String>('md'),
      title: read<String>('title'),
      attach: read<bool>('attach') ?? false,
      kind: read<String>('kind'),
      size: read<int>('size'),
      extra: attributes == null ? null : Map.unmodifiable(extra),
    ).._check(stored);
  }

  void _check(bool stored) {
    if (!_id.hasMatch(id)) throw FormatException('invalid_id: $id');
    final source = ref;
    final note = md;
    if (source != null && note != null ||
        source == null && note == null && !stored) {
      throw FormatException('invalid_source: $id');
    }
    if ((title?.length ?? 0) > 200 && !stored) {
      throw FormatException('title_too_long: $id');
    }
    // A stored ref is the service's pinned source, not the one that was sent.
    if (source != null &&
        !stored &&
        (source.trim() != source ||
            !_upload.hasMatch(source) &&
                parseArtifactRef(source) == null &&
                parseCanvasRef(source)?.frameId == null)) {
      throw FormatException('invalid_ref: $id');
    }
    if (note != null &&
        (note.trim().isEmpty ||
            utf8.encode(note).length > maxMessageNoteBytes)) {
      throw FormatException('invalid_md: $id');
    }
    if (kind?.trim().isEmpty == true || (size ?? 0) < 0) {
      throw FormatException('invalid_descriptor: $id');
    }
    if (extra != null && utf8.encode(jsonEncode(extra)).length > 1024) {
      throw FormatException('extra_too_large: $id');
    }
  }

  bool get isNote => kind == 'note' || kind == null && ref == null;
  bool get isFile =>
      kind == 'file' || kind == null && (ref?.startsWith('upload:') ?? false);

  Map<String, dynamic> toJson() => {
        'id': id,
        if (ref != null) 'ref': ref,
        if (md != null) 'md': md,
        if (title != null) 'title': title,
        if (attach) 'attach': true,
        if (kind != null) 'kind': kind,
        if (size != null) 'size': size,
        if (extra != null) 'extra': extra,
      };
}

List<MessageItem> parseMessageItems(Object? raw) => _parseItems(raw, false);

// A stored note's text is only fetched when the reader opens it.
List<MessageItem> parseStoredMessageItems(Object? raw) =>
    _parseItems(raw, true);

List<MessageItem> _parseItems(Object? raw, bool stored) {
  if (raw == null) return const [];
  if (raw is! List || raw.length > maxMessageItems) {
    throw const FormatException('invalid_meta');
  }
  final items = [for (final entry in raw) MessageItem._parse(entry, stored)];
  if (items.map((item) => item.id).toSet().length != items.length) {
    throw const FormatException('duplicate_id');
  }
  if (!stored) _checkLinks('', items);
  return items;
}

/// Whether a message shows something even without words.
bool hasAttachedItem(Object? meta) =>
    meta != null && storedMessageItems(meta).any((item) => item.attach);

/// A received list. One the app cannot read opens nothing, so its links read
/// as plain words.
List<MessageItem> storedMessageItems(Object? raw) {
  try {
    return parseStoredMessageItems(raw);
  } on FormatException {
    return const [];
  }
}

void validateMessageItems(String body, List<MessageItem> items) {
  if (items.length > maxMessageItems)
    throw const FormatException('too_many_items');
  for (final item in items) {
    item._check(false);
  }
  _checkLinks(body, items);
  if (!items.any((item) => item.attach) &&
      visibleMessageWords(body).trim().isEmpty) {
    throw const FormatException('nothing_visible');
  }
}

void _checkLinks(String body, List<MessageItem> items) {
  final byId = {for (final item in items) item.id: item};
  if (byId.length != items.length) throw const FormatException('duplicate_id');
  final visiting = <String>{};
  final visited = <String>{};
  void visit(String id) {
    if (visited.contains(id)) return;
    final item = byId[id];
    if (item == null) throw FormatException('missing_item: $id');
    if (!visiting.add(id)) throw FormatException('item_cycle: $id');
    for (final link in messageItemLinks(item.md ?? '')) {
      visit(link.id);
    }
    visiting.remove(id);
    visited.add(id);
  }

  for (final link in messageItemLinks(body)) {
    visit(link.id);
  }
  for (final id in byId.keys) {
    visit(id);
  }
}

/// Why a send was refused, in words the writer can act on.
String messageItemProblem(FormatException error) {
  final reason = error.message;
  if (reason == 'nothing_visible')
    return 'Add words or attach an item to send.';
  if (reason == 'too_many_items')
    return 'Up to $maxMessageItems items per message.';
  if (reason.startsWith('missing_item')) {
    return 'A link in your words opens an item that is not here. Remove the link or add the item.';
  }
  if (reason.startsWith('item_cycle')) {
    return 'Two notes link to each other. Remove one of the links.';
  }
  return 'An item with this message cannot be sent. Remove it and add it again.';
}

/// The service's item codes in the writer's words; its own name ids and
/// sources. Null for any other refusal.
String? messageItemRefusal(Object? code) => switch (code) {
      'source_unavailable' ||
      'item_not_saved' =>
        'An attached file is no longer available. Remove it and add it again.',
      'items_unsupported' => 'Attachments cannot be sent here.',
      'invalid_voice_note' => 'This voice note cannot be sent here.',
      'nothing_visible' ||
      'too_many_items' ||
      'missing_item' ||
      'missing_id' ||
      'invalid_id' ||
      'duplicate_id' ||
      'missing_source' ||
      'conflicting_sources' ||
      'invalid_reference' ||
      'title_too_long' ||
      'note_too_large' ||
      'extra_too_large' ||
      'source_not_shared' ||
      'invalid_meta' =>
        messageItemProblem(FormatException('$code')),
      'circular_items' =>
        messageItemProblem(const FormatException('item_cycle')),
      _ => null,
    };

/// Words in a message that open an item. [start] and [end] cover the whole
/// link, [label] is the words as written.
typedef MessageItemLink = ({String id, int start, int end, String label});

const messageItemTag = 'message-item';
const _linkPattern =
    r'\[((?:\\.|[^\[\]\\\n])+)\]\(meta:([A-Za-z0-9_-]{1,32})\)';
final _link = RegExp(_linkPattern);
final _cutLink = RegExp(r'\[((?:\\.|[^\[\]\\\n])+)\]\(meta:[A-Za-z0-9_-]*$');

/// `[words](meta:id)` in Markdown. Code never reaches it.
class MessageItemSyntax extends md.InlineSyntax {
  MessageItemSyntax() : super(_linkPattern, startCharacter: 0x5B);

  @override
  bool onMatch(md.InlineParser parser, Match match) {
    final label = match[1]!
        .replaceAllMapped(RegExp(r'\\(.)'), (m) => m[1]!)
        .replaceAll(RegExp(r'\*\*|__|~~|`'), '');
    parser.addNode(
      md.Element.text(messageItemTag, label)
        ..attributes['id'] = match[2]!.toLowerCase(),
    );
    return true;
  }
}

/// The links in [body] that Markdown really draws, in order. Numbering each
/// candidate and parsing once keeps this in step with the renderer on code.
List<MessageItemLink> messageItemLinks(String body) {
  if (!body.contains('](meta:')) return const [];
  final found = _link.allMatches(body).toList();
  if (found.isEmpty) return const [];
  final numbered = StringBuffer();
  var at = 0;
  for (final (i, m) in found.indexed) {
    numbered
      ..write(body.substring(at, m.start))
      ..write('[${m[1]}](meta:$i)');
    at = m.end;
  }
  numbered.write(body.substring(at));
  final drawn = <int>{};
  void walk(List<md.Node>? nodes) {
    for (final node in nodes ?? const <md.Node>[]) {
      if (node is! md.Element) continue;
      if (node.tag == messageItemTag) {
        if (int.tryParse(node.attributes['id']!) case final n?) drawn.add(n);
      }
      walk(node.children);
    }
  }

  walk(md.Document(
    extensionSet: md.ExtensionSet.gitHubFlavored,
    inlineSyntaxes: [MessageItemSyntax()],
  ).parse(numbered.toString()));
  return [
    for (final (i, m) in found.indexed)
      if (drawn.contains(i))
        (id: m[2]!.toLowerCase(), start: m.start, end: m.end, label: m[1]!),
  ];
}

/// [body] as read: item links become their words. For alerts, lists, copy,
/// quotes, search and forwards.
String visibleMessageWords(String body) {
  if (!body.contains('](meta:')) return body;
  var words = body;
  for (final link in messageItemLinks(body).reversed) {
    words = words.replaceRange(link.start, link.end, link.label);
  }
  // A preview limit can end inside a link.
  return words.replaceFirstMapped(_cutLink, (m) => m[1]!);
}

/// [body] with the links to [id] turned back into plain words.
String unlinkMessageItem(String body, String id) {
  for (final link in messageItemLinks(body).reversed) {
    if (link.id == id) {
      body = body.replaceRange(link.start, link.end, link.label);
    }
  }
  return body;
}

/// [body] with the links to [from] opening [to] instead.
String relinkMessageItem(String body, String from, String to) {
  for (final link in messageItemLinks(body).reversed) {
    if (link.id == from) {
      body = body.replaceRange(link.start, link.end, '[${link.label}](meta:$to)');
    }
  }
  return body;
}

/// An opened item: a note's Markdown or a file's bytes.
class MessageItemContent {
  const MessageItemContent(this.bytes, this.type, {this.path});
  final List<int> bytes;

  /// Where the service keeps a file, for the app's own viewer.
  final String? path;

  /// The media type, without parameters.
  final String type;

  String get text => utf8.decode(bytes, allowMalformed: true);
}

/// What an untitled note is called: its first words, never its id.
String noteTitle(String markdown) {
  for (final raw in visibleMessageWords(markdown).split('\n')) {
    final line = raw
        .replaceFirst(RegExp(r'^[\s#>*-]+'), '')
        .replaceAll(RegExp(r'[*`]'), '')
        .trim();
    if (!RegExp(r'[\p{L}\p{N}]', unicode: true).hasMatch(line)) continue;
    final chars = line.characters;
    return chars.length <= 60 ? line : '${'${chars.take(59)}'.trimRight()}…';
  }
  return 'Note';
}

/// Its message has not reached the service, which is where it opens from.
class MessageItemPending implements Exception {
  const MessageItemPending();
}

/// Deleted or not shared with this reader; the service does not say which.
class MessageItemGone implements Exception {
  const MessageItemGone();
}
