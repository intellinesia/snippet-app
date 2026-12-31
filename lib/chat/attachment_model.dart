import 'message_items.dart';

/// A file a message carries: the daemon's `attachments` entry, or the same
/// shape read back from a marker line in an older body. Up to eight items per message.
class MessageAttachment {
  const MessageAttachment({
    required this.path,
    required this.name,
    required this.kind,
    this.mime = '',
    this.size,
    this.voiceNote = false,
    this.duration,
    this.item,
  });

  final MessageItem? item;
  final String path;
  bool get isVisibleFile => path.isNotEmpty && (item?.attach ?? true);

  /// A file on its way out where the service takes no items yet.
  factory MessageAttachment.local(String path,
      {String? name, bool voiceNote = false}) {
    final shown = (name ?? '').trim();
    return MessageAttachment(
      path: path,
      name: shown.isEmpty ? attachmentBaseName(path) : shown,
      kind: attachmentKindOf(shown.isEmpty ? path : shown),
      voiceNote: voiceNote,
    );
  }

  /// An item on its way out. [path] is where the app itself previews a file.
  factory MessageAttachment.of(MessageItem item,
          {String? path, String name = '', bool voiceNote = false}) =>
      MessageAttachment(
        item: item,
        path: path ?? '',
        name: name,
        kind: path == null
            ? 'item'
            : attachmentKindOf(name.isEmpty ? path : name),
        voiceNote: voiceNote,
      );

  /// The original file name, for display; uploads store under another name.
  final String name;

  /// `image`, `audio` or `file`.
  final String kind;
  final String mime;
  final int? size;

  /// Recorded using the chat microphone, not inferred from a file extension.
  final bool voiceNote;

  /// How long the audio runs, when the daemon knows.
  final Duration? duration;

  bool get isImage => kind == 'image';
  bool get isAudio => kind == 'audio';

  static MessageAttachment? fromJson(Object? j) {
    if (j is! Map) return null;
    final path = '${j['path'] ?? ''}'.trim();
    if (path.isEmpty) return null;
    final name = '${j['name'] ?? ''}'.trim();
    final kind = j['kind'];
    return MessageAttachment(
      path: path,
      name: name.isEmpty ? attachmentBaseName(path) : name,
      kind: kind == 'image' || kind == 'audio' || kind == 'file'
          ? kind as String
          : attachmentKindOf(path),
      mime: j['mime'] is String ? j['mime'] as String : '',
      size: (j['size'] as num?)?.toInt(),
      voiceNote: kind == 'audio' && j['voice_note'] == true,
      duration: switch (j['duration_ms']) {
        final num ms when ms > 0 => Duration(milliseconds: ms.toInt()),
        _ => null,
      },
    );
  }

  /// The daemon's `attachments` field; empty when absent or malformed.
  static List<MessageAttachment> listFrom(Object? field) => [
    if (field is List)
      for (final j in field)
        if (fromJson(j) case final a?) a,
  ];

  /// The send shape: a `meta` entry for an item, otherwise `{path, name?}`,
  /// name only when the stored file differs.
  Map<String, dynamic> toSend() => item != null
      ? {
          // The service works out kind and size, and refuses both.
          ...item!.toJson()
            ..remove('kind')
            ..remove('size'),
          if (voiceNote) 'voice_note': true,
        }
      : {
          'path': path,
          if (voiceNote && isAudio) 'voice_note': true,
          if (name.isNotEmpty && name != attachmentBaseName(path)) 'name': name,
        };

  /// The read shape, used for optimistic local rows before the daemon echoes.
  Map<String, Object> toJson() => {
    'path': path,
    'name': name,
    'kind': kind,
    if (voiceNote && isAudio) 'voice_note': true,
    if (mime.isNotEmpty) 'mime': mime,
    if (size != null) 'size': size!,
    if (duration != null) 'duration_ms': duration!.inMilliseconds,
  };

  /// The canonical marker the daemon appends for the model (attachments.rs).
  String get marker {
    final file = attachmentBaseName(path);
    final clean = _cleanName(name);
    final label = clean.isEmpty || clean == file ? '' : '$clean; ';
    return isImage
        ? '[attached image — ${label}call view_image on this exact path to see it: $path]'
        : voiceNote && isAudio
        ? '[attached file — ${label}recorded voice note: $path]'
        : '[attached file — ${label}read it at this exact path: $path]';
  }

  /// One short label for previews: "Photo", "Voice note", "File report.pdf".
  String get label => switch (kind) {
    'image' => 'Photo',
    'audio' => voiceNote ? 'Voice note' : 'Audio',
    _ => 'File $name'.trim(),
  };
}

String attachmentBaseName(String path) {
  final parts = path.split('/').where((p) => p.isNotEmpty);
  return parts.isEmpty ? path : parts.last;
}

const _audioExts = {
  'aac', 'flac', 'm4a', 'mp3', 'oga', 'ogg', 'opus', 'wav', 'webm', //
};
const _imageExts = {'png', 'jpg', 'jpeg', 'gif', 'webp', 'heic', 'bmp'};

/// The daemon's kind rule: audio by extension, images except SVG, else file.
String attachmentKindOf(String path, {bool imageMarker = false}) {
  final dot = path.lastIndexOf('.');
  final ext = dot < 0 ? '' : path.substring(dot + 1).toLowerCase();
  if (_audioExts.contains(ext)) return 'audio';
  if (imageMarker || _imageExts.contains(ext)) return 'image';
  return 'file';
}

String _cleanName(String name) => name
    .replaceAll(RegExp(r'[\[\]/:;\n\r]'), ' ')
    .split(RegExp(r'\s+'))
    .where((w) => w.isNotEmpty)
    .join(' ');

final RegExp _markerRe = RegExp(
  r'\[attached (image|file)(?: — ([^\]/]*?))?:?\s*(/[^\]]+)\]',
);

/// Attachments named by marker lines in [text], the daemon's parse rule.
List<MessageAttachment> parseAttachmentMarkers(String text) {
  if (!text.contains('[attached ')) return const [];
  return [
    for (final m in _markerRe.allMatches(text))
      () {
        final path = m[3]!.trim();
        final desc = m[2];
        final i = desc?.indexOf('; ') ?? -1;
        final name = i > 0 ? desc!.substring(0, i).trim() : '';
        return MessageAttachment(
          path: path,
          name: name.isEmpty ? attachmentBaseName(path) : name,
          kind: attachmentKindOf(path, imageMarker: m[1] == 'image'),
          voiceNote: attachmentKindOf(path) == 'audio' &&
              desc?.split('; ').last.trim() == 'recorded voice note',
        );
      }(),
  ];
}

/// A message's attachments: the daemon field when present, else its markers.
List<MessageAttachment> messageAttachments(Object? field, String body) {
  final listed = MessageAttachment.listFrom(field);
  return listed.isNotEmpty ? listed : parseAttachmentMarkers(body);
}

/// An uploaded file as an item. [ref] is the service's name for it.
MessageItem uploadItem(String id, String ref, String name,
        {required bool attach}) =>
    MessageItem(
        id: id,
        title: name.isEmpty ? null : name,
        ref: ref,
        attach: attach);

/// The request field [files] travel in. One send never carries both.
Map<String, dynamic> sentAttachments(List<MessageAttachment> files) =>
    files.isEmpty
        ? const {}
        : {
            files.first.item != null ? 'meta' : 'attachments': [
              for (final a in files) a.toSend()
            ]
          };
