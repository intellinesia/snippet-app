import '../../api.dart';
import '../../canvas/artifact_cards.dart';
import '../../markdown_preview.dart' show plainPreview;
import '../../models.dart';
import '../desk_list_model.dart';

/// The kinds the desktop list and gallery filter by.
const artifactKinds = <(String?, String)>[
  (null, 'All'),
  ('document', 'Documents'),
  ('canvas', 'Canvases'),
  ('image', 'Images'),
  ('pdf', 'PDFs'),
  ('file', 'Files'),
];

typedef ArtifactType = ({String label, String icon});

String _ext(String name) {
  final file = name.trim().split('/').last;
  final dot = file.lastIndexOf('.');
  return dot > 0 ? file.substring(dot + 1).toLowerCase() : '';
}

/// What a card is, in a word: finer than the daemon's five kinds.
ArtifactType artifactType(ArtifactCard c) {
  switch (c.kind) {
    case 'canvas':
      return (label: 'Canvas', icon: 'grid');
    case 'image':
      return (label: 'Image', icon: 'image');
    case 'pdf':
      return (label: 'PDF', icon: 'file-text');
    case 'document':
      return switch (c.subkind) {
        'html' => (label: 'Web page', icon: 'web'),
        'csv' => (label: 'Table', icon: 'list'),
        'code' => (label: 'Code', icon: 'file-code'),
        _ => (label: 'Document', icon: 'file-text'),
      };
  }
  // Some producers record the file's path as its author.
  final path = c.author?.contains('/') ?? false ? c.author! : '';
  final ext = _ext(path).isEmpty ? _ext(c.title) : _ext(path);
  return switch (c.subkind) {
    'video' => (label: 'Video', icon: 'play'),
    'audio' => (label: 'Audio', icon: 'mic'),
    'html' => (label: 'Web page', icon: 'web'),
    'code' => (label: 'Code', icon: 'file-code'),
    _ => switch (ext) {
        'mp4' || 'mov' || 'webm' || 'mkv' || 'm4v' || 'avi' => (
            label: 'Video',
            icon: 'play'
          ),
        'mp3' || 'wav' || 'm4a' || 'ogg' || 'flac' || 'aac' => (
            label: 'Audio',
            icon: 'mic'
          ),
        'apk' || 'aab' || 'ipa' || 'dmg' || 'deb' || 'exe' || 'msi' => (
            label: 'App',
            icon: 'folder'
          ),
        'zip' || 'gz' || 'tgz' || 'tar' || '7z' => (
            label: 'Archive',
            icon: 'folder'
          ),
        _ => (label: 'File', icon: 'file'),
      },
  };
}

/// Who made [c], or null when that is not an agent we know.
String? artifactMaker(ArtifactCard c, Map<String, String> agentNames) {
  final author = c.author?.trim() ?? '';
  if (author.isEmpty) return null;
  if (author == 'user') return 'you';
  final byId = agentNames[author];
  if (byId != null) return byId;
  final low = author.toLowerCase();
  return agentNames.values.where((n) => n.toLowerCase() == low).firstOrNull;
}

/// "Document from Sashy", or just "Document".
String artifactSource(ArtifactCard c, Map<String, String> agentNames) {
  final maker = artifactMaker(c, agentNames);
  final type = artifactType(c).label;
  return maker == null ? type : '$type from $maker';
}

int artifactAt(ArtifactCard c) =>
    (c.updatedAt?.millisecondsSinceEpoch ?? 0) ~/ 1000;

/// The cards under the same day headings as the inbox, newest first.
List<(String, List<ArtifactCard>)> artifactSections(
    Iterable<ArtifactCard> cards, DateTime now) {
  final byKey = {for (final c in cards) c.id: c};
  return [
    for (final s in deskSections([
      for (final c in byKey.values)
        DeskItem(key: c.id, title: c.displayTitle, at: artifactAt(c)),
    ], now))
      (s.label, [for (final i in s.items) byKey[i.key]!]),
  ];
}

/// The gallery's columns in a window this wide.
int artifactColumns(double window) => window < 924
    ? 2
    : window < 1240
        ? 3
        : 4;

typedef ArtifactLine = ({String text, bool heading});

/// The start of a document as a card shows it: headings and plain paragraphs.
List<ArtifactLine> artifactFirstLines(String source, {int max = 6}) {
  final text = source.replaceFirst(
      RegExp(r'^\s*---\r?\n[\s\S]*?\r?\n---[ \t]*(\r?\n|$)'), '');
  final out = <ArtifactLine>[];
  final block = <String>[];
  var fenced = false;
  void flush() {
    final plain = plainPreview(block.join('\n')).trim();
    block.clear();
    if (plain.isNotEmpty) out.add((text: plain, heading: false));
  }

  for (final raw in text.split('\n')) {
    if (out.length >= max) break;
    final line = raw.trim();
    if (line.startsWith('```') || line.startsWith('~~~')) {
      flush();
      fenced = !fenced;
      continue;
    }
    if (fenced) continue;
    final heading = RegExp(r'^#{1,6}\s+(.+?)\s*#*$').firstMatch(line);
    if (heading != null) {
      flush();
      final plain = plainPreview(heading[1]!).trim();
      if (plain.isNotEmpty) out.add((text: plain, heading: true));
      continue;
    }
    final rule = RegExp(r'^([-*_])(\s*\1){2,}$').hasMatch(line);
    if (line.isEmpty || rule || line.startsWith('|')) {
      flush();
      continue;
    }
    if (RegExp(r'^([-*+•]|\d+[.)])\s').hasMatch(line)) flush();
    block.add(line);
  }
  flush();
  return out.take(max).toList();
}

/// A document card's own words. [code] keeps them as written.
class ArtifactWords {
  const ArtifactWords(this.lines, {this.code = false});
  final List<ArtifactLine> lines;
  final bool code;
}

/// Loads the first lines of document cards, each version once.
class ArtifactPreviews {
  ArtifactPreviews(this.client);
  final DaemonClient client;
  final _sessions = <String, Future<List<ArtifactInfo>>>{};
  final _words = <String, Future<ArtifactWords?>>{};

  Future<ArtifactWords?> words(ArtifactCard c) =>
      _words['${c.id}@${c.rev}'] ??= _load(c).catchError((Object _) {
        _words.remove('${c.id}@${c.rev}');
        return null;
      });

  Future<ArtifactWords?> _load(ArtifactCard c) async {
    final ref = c.documentRef;
    if (ref == null) return null;
    Future<ArtifactInfo?> find() async =>
        (await (_sessions[ref.session] ??= client.artifacts(ref.session)))
            .where((a) => a.id == ref.id)
            .firstOrNull;
    ArtifactInfo? info;
    try {
      info = await find();
      if (info == null || (info.latest?.n ?? 0) < c.rev) {
        _forget(ref.session);
        info = await find();
      }
    } catch (_) {
      _forget(ref.session);
      rethrow;
    }
    final v = info?.latest;
    if (info == null || v == null) return null;
    final code = info.kind == 'code' || info.kind == 'csv';
    if (!code && info.kind != 'markdown') return null;
    final text = await client.artifactText(v.url);
    if (!code) {
      final lines = artifactFirstLines(text);
      return lines.isEmpty ? null : ArtifactWords(lines);
    }
    final lines = [
      for (final l in text.split('\n').take(12))
        (text: l.trimRight(), heading: false)
    ];
    return text.trim().isEmpty ? null : ArtifactWords(lines, code: true);
  }

  void _forget(String session) {
    _sessions.remove(session);
  }
}
