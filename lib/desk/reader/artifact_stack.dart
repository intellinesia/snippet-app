import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:markdown/markdown.dart' as md;

import '../../api.dart';
import '../../models.dart' show ArtifactVersion;
import '../../canvas/canvas_link.dart' show CanvasRef, parseCanvasRef;
import '../../canvas/canvas_nav.dart' show openCanvas;
import '../../canvas/canvas_link_card.dart' show CanvasLinkCard;
import '../../screens/artifact_viewer.dart'
    show artifactIcon, artifactKindLabel, openArtifact;
import '../../theme.dart';
import '../../widgets.dart';
import '../../media_views.dart' show MediaKind, baseName, mediaKindOf;
import 'picture_stack.dart';
import 'preview_fit.dart';
import 'preview_media.dart';

/// An artifact an agent shared, as the stack needs it.
typedef StackArtifact = ({
  String session,
  String id,
  int version,
  String title,
  String kind,
  String caption,
});

const _prefix = 'artifact:';

/// A canvas shared in chat goes in a stack as an artifact of kind `canvas`:
/// its id is the `canvas:` link and its version the link's revision.
StackArtifact canvasStackArtifact(CanvasRef ref, String title) => (
      session: '',
      id: ref.format(),
      version: ref.rev ?? 0,
      title: title,
      kind: 'canvas',
      caption: '',
    );

/// Opens what a stack card stands for: a canvas on its own page, anything
/// else in the artifact viewer.
void openStackArtifact(
    BuildContext context, DaemonClient client, StackArtifact a) {
  if (a.kind == 'canvas') {
    final ref = parseCanvasRef(a.id);
    openCanvas(context,
        canvasId: ref?.canvasId,
        frameId: ref?.frameId,
        elId: ref?.elId,
        rev: ref?.rev,
        title: a.title);
    return;
  }
  openArtifact(context,
      client: client, session: a.session, id: a.id, version: a.version);
}

ImageProvider _imageOf(DaemonClient client, StackArtifact a, String url) =>
    client.artifactImage(url);

/// A shared canvas's front: its frame, sharp at any size, following a live
/// link's new revisions.
Widget _canvasCover(DaemonClient client, StackArtifact a,
    {Key? key,
    required ValueChanged<Size> onSize,
    required VoidCallback onLost}) {
  final ref = parseCanvasRef(a.id);
  if (ref == null) {
    WidgetsBinding.instance.addPostFrameCallback((_) => onLost());
    return ColoredBox(color: AppColors.surface2);
  }
  return CanvasLinkCard.cover(
      key: key,
      title: a.title,
      canvasRef: ref,
      daemonClient: client,
      onSize: (s) => onSize(_capTall(s)),
      onLost: onLost);
}

/// Runs [f] now, or after this frame when a build is under way, and makes
/// sure that frame comes.
void _soon(State s, VoidCallback f) {
  void run() {
    if (s.mounted) f();
  }

  if (SchedulerBinding.instance.schedulerPhase ==
      SchedulerPhase.persistentCallbacks) {
    WidgetsBinding.instance.addPostFrameCallback((_) => run());
    WidgetsBinding.instance.scheduleFrame();
  } else {
    run();
  }
}

/// The quiet words for something with no preview: its kind, and a version
/// when it has one.
String kindLine(StackArtifact a) {
  var kind = artifactKindLabel(a.kind);
  // A video says how long it runs, once that's known.
  final length = a.kind == 'video' ? videoLengths.value[a.id] : null;
  if (length != null) kind = '$kind \u00b7 ${videoClock(length)}';
  return a.version > 0 ? '$kind \u00b7 v${a.version}' : kind;
}

/// A canvas or a web page is a page: its top is what to show.
Alignment _alignOf(StackArtifact a) => a.kind == 'canvas' || a.kind == 'html'
    ? Alignment.topLeft
    : Alignment.center;

/// The tallest a page's card gets, as height over width: a taller page shows
/// its top.
const double kTallPageShape = 1.25;

Size _capTall(Size s) => s.width > 0 && s.height / s.width > kTallPageShape
    ? Size(s.width, s.width * kTallPageShape)
    : s;

/// How long to wait, one after another, for a new web page's picture.
@visibleForTesting
List<Duration> kStillWaits = const [
  Duration(seconds: 2),
  Duration(seconds: 3),
  Duration(seconds: 4),
];

/// The stack's item for an artifact: a path no file has, which only the
/// artifact cover reads.
StackItem stackItemOf(StackArtifact a) =>
    (path: '$_prefix${a.session}/${a.id}@${a.version}', caption: a.title);

/// Pictures, pages, documents and other artifacts sent one after another, as
/// one stack: the same arrows, count and grid as the picture stack, a real
/// preview on the front card where the artifact has one, and a plain sheet
/// with its name where it does not. Files on the machine may sit in the same
/// stack, in the order they came.
class ArtifactStack extends StatefulWidget {
  const ArtifactStack({
    super.key,
    required this.client,
    required this.items,
    required this.artifacts,
    required this.onOpenFile,
    this.onDownload,
  });

  final DaemonClient client;

  /// Everything in order: artifacts by [stackItemOf], files by their path.
  final List<StackItem> items;

  /// The artifacts among [items], by their stack path.
  final Map<String, StackArtifact> artifacts;
  final void Function(StackItem item) onOpenFile;
  final void Function(StackItem item)? onDownload;

  @override
  State<ArtifactStack> createState() => _ArtifactStackState();
}

/// What an artifact is, by its file where its kind doesn't say: a video an
/// agent shared is stored as a plain `file`, so its name tells.
String effectiveKind(StackArtifact a, {String? entry}) {
  if (a.kind != 'file' && a.kind != 'video') return a.kind;
  final e = entry ?? _entryNames['${a.session}/${a.id}@${a.version}'];
  if (e == null || e.isEmpty) return a.kind;
  if (isVideoEntry(e)) return 'video';
  if (e.toLowerCase().endsWith('.pdf')) return 'pdf';
  return a.kind;
}

/// Each `file` artifact's file name, once read, for the session.
final _entryNames = <String, String>{};
final _entryReads = <String, Future<void>>{};

/// Reads what a `file` artifact's file is, then calls [done] once if that
/// changes how it shows.
void readArtifactEntry(
    DaemonClient client, StackArtifact a, VoidCallback done) {
  if (a.kind != 'file') return;
  final key = '${a.session}/${a.id}@${a.version}';
  if (_entryNames.containsKey(key)) return;
  _entryReads.putIfAbsent(key, () async {
    try {
      final all = await client.artifacts(a.session);
      final info = all.where((x) => x.id == a.id).firstOrNull;
      final v = info?.version(a.version) ?? info?.latest;
      _entryNames[key] =
          v == null ? '' : (v.entry.isNotEmpty ? v.entry : v.source);
    } catch (_) {
      _entryNames[key] = '';
    }
  }).then((_) {
    if (effectiveKind(a) != a.kind) done();
  });
}

/// Kinds that give a real preview without running anything: a picture, or
/// text drawn as text. A web page would need its scripts run, or a still
/// made by the service, so it is a small card with its name.
const _withPreview = {
  'image',
  'svg',
  'markdown',
  'code',
  'csv',
  'html',
  'canvas',
  'pdf',
  'video',
};

/// Artifacts whose preview could not load, kept for the session.
final _noPreview = <String>{};

class _ArtifactStackState extends State<ArtifactStack> {
  @override
  void initState() {
    super.initState();
    _readEntries();
  }

  @override
  void didUpdateWidget(ArtifactStack old) {
    super.didUpdateWidget(old);
    _readEntries();
  }

  void _readEntries() {
    for (final a in widget.artifacts.values) {
      readArtifactEntry(
          widget.client, a, () => _soon(this, () => setState(() {})));
    }
  }

  bool _plain(StackItem item) {
    final a = widget.artifacts[item.path];
    return a != null &&
        (!_withPreview.contains(effectiveKind(a)) ||
            _noPreview.contains(item.path));
  }

  void _lost(StackItem item) {
    if (!_noPreview.add(item.path)) return;
    _soon(this, () => setState(() {}));
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
      // A video's caption gains its length once its first frame loads.
      valueListenable: videoLengths,
      builder: (context, _, __) => PictureStack(
            client: widget.client,
            items: widget.items,
            plain: _plain,
            // A picture that shows itself needs no name under it; one that
            // didn't load keeps its name, as documents and pages do.
            picture: (item) {
              final a = widget.artifacts[item.path];
              if (a == null) return mediaKindOf(item.path) == MediaKind.image;
              return const {'image', 'svg', 'canvas'}
                      .contains(effectiveKind(a)) &&
                  !_noPreview.contains(item.path);
            },
            onOpen: (item) {
              final a = widget.artifacts[item.path];
              if (a == null) return widget.onOpenFile(item);
              openStackArtifact(context, widget.client, a);
            },
            onDownload: widget.onDownload == null
                ? null
                : (item) {
                    if (!widget.artifacts.containsKey(item.path)) {
                      widget.onDownload!(item);
                    }
                  },
            cover: (item, small, onSize) {
              final a = widget.artifacts[item.path];
              if (a == null) return null;
              if (_plain(item)) {
                // Among previews it takes the stack's size and shows its kind;
                // its name is under the stack. Alone, it is a small card.
                return widget.items.every(_plain)
                    ? ArtifactPlainCard(
                        key: ValueKey('plain ${item.path}'),
                        artifact: a,
                        small: small)
                    : _KindSheet(
                        key: ValueKey('kind ${item.path}'),
                        artifact: a,
                        small: small,
                        failed: _noPreview.contains(item.path));
              }
              if (a.kind == 'canvas') {
                return _canvasCover(widget.client, a,
                    key: ValueKey('cover ${item.path}'),
                    onSize: onSize,
                    onLost: () => _lost(item));
              }
              return _ArtifactCover(
                  key: ValueKey('cover ${item.path}'),
                  client: widget.client,
                  artifact: _withKind(a),
                  small: small,
                  onSize: onSize,
                  onLost: () => _lost(item));
            },
            meta: (item) {
              final a = widget.artifacts[item.path];
              return a == null ? '' : kindLine(_withKind(a));
            },
          ));
}

/// The artifact with the kind its file shows it to be.
StackArtifact _withKind(StackArtifact a) {
  final k = effectiveKind(a);
  return k == a.kind
      ? a
      : (
          session: a.session,
          id: a.id,
          version: a.version,
          title: a.title,
          kind: k,
          caption: a.caption
        );
}

/// What each artifact's preview turned out to be, kept for the session, so
/// scrolling back or flipping never loads it again.
final _previews =
    <String, Future<({String? url, String? text, String? media})?>>{};

/// The previews that have arrived, so a card drawn again, such as in the
/// grid, shows its preview at once instead of a loading block.
final _arrived = <String, ({String? url, String? text, String? media})?>{};

class _ArtifactCover extends StatefulWidget {
  const _ArtifactCover(
      {super.key,
      required this.client,
      required this.artifact,
      required this.small,
      required this.onSize,
      this.onText,
      required this.onLost});
  final DaemonClient client;
  final StackArtifact artifact;
  final bool small;
  final ValueChanged<Size> onSize;

  /// The text a document, code or table preview shows.
  final ValueChanged<String>? onText;

  /// The preview could not load: the stack shows the small card instead.
  final VoidCallback onLost;

  @override
  State<_ArtifactCover> createState() => _ArtifactCoverState();
}

class _ArtifactCoverState extends State<_ArtifactCover> {
  late final Future<({String? url, String? text, String? media})?> _preview;
  ImageStream? _stream;
  ImageStreamListener? _listener;

  StackArtifact get _a => widget.artifact;

  @override
  void initState() {
    super.initState();
    final key = '${_a.session}/${_a.id}@${_a.version}';
    _preview = _previews.putIfAbsent(key, _load);
    _preview.then((d) {
      _arrived[key] = d;
      if (!mounted) return;
      if (d == null || (d.url == null && (d.text ?? '').trim().isEmpty)) {
        widget.onLost();
      } else if (d.media != null) {
        // The page or the video gives its own shape as it draws.
      } else if (d.url != null) {
        _measure(d.url!);
      } else if (d.text != null) {
        widget.onText?.call(d.text!);
      }
    }, onError: (_) {
      if (mounted) widget.onLost();
    });
  }

  /// Reads the picture's own size, so the card takes its shape, and hears
  /// when it cannot load.
  void _measure(String url) {
    final stream = _imageOf(widget.client, _a, url)
        .resolve(createLocalImageConfiguration(context));
    final l = ImageStreamListener((info, _) {
      widget.onSize(
          Size(info.image.width.toDouble(), info.image.height.toDouble()));
      info.dispose();
    }, onError: (_, __) {
      if (mounted) widget.onLost();
    });
    _stream = stream..addListener(l);
    _listener = l;
  }

  @override
  void dispose() {
    final l = _listener;
    if (l != null) _stream?.removeListener(l);
    super.dispose();
  }

  Future<({String? url, String? text, String? media})?> _load() async {
    final all = await widget.client.artifacts(_a.session);
    final info = all.where((x) => x.id == _a.id).firstOrNull;
    final v = info?.version(_a.version) ?? info?.latest;
    if (v == null) return null;
    if (_a.kind == 'image' || _a.kind == 'svg') {
      return (url: v.url, text: null, media: null);
    }
    if (_a.kind == 'html') return _still(v);
    final kind =
        effectiveKind(_a, entry: v.entry.isNotEmpty ? v.entry : v.source);
    if (kind == 'pdf' || kind == 'video') {
      return (url: v.url, text: null, media: kind);
    }
    final text = await widget.client.artifactText(v.url);
    // The start is enough for a preview; a line that runs past it is cut.
    return (
      url: null,
      media: null,
      text: text.length > kPreviewChars
          ? '${text.substring(0, kPreviewChars)}$kCutMark'
          : text
    );
  }

  /// A web page shows the picture the server took of it. The first look at a
  /// new page starts that picture, so wait a few seconds for it; with an
  /// older server, or when it doesn't come, the page keeps its icon and name.
  Future<({String? url, String? text, String? media})?> _still(
      ArtifactVersion v) async {
    if (v.stillUrl != null) return (url: v.stillUrl, text: null, media: null);
    if (!v.stillsOffered) return null;
    for (final wait in kStillWaits) {
      await Future<void>.delayed(wait);
      final all = await widget.client.artifacts(_a.session);
      final info = all.where((x) => x.id == _a.id).firstOrNull;
      final again = info?.version(_a.version) ?? info?.latest;
      if (again?.stillUrl != null) {
        return (url: again!.stillUrl, text: null, media: null);
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
        future: _preview,
        initialData: _arrived['${_a.session}/${_a.id}@${_a.version}'],
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done && !snap.hasData) {
            return _loading();
          }
          final d = snap.data;
          if (snap.hasError || d == null) {
            return ColoredBox(color: AppColors.surface2);
          }
          if (d.media == 'pdf') {
            return PdfFirstPageCover(
                uri: widget.client.artifactUri(d.url!),
                width: widget.small ? 360 : 720,
                onSize: widget.onSize,
                onLost: widget.onLost);
          }
          if (d.media == 'video') {
            return VideoCover(
                uri: widget.client.artifactUri(d.url!),
                small: widget.small,
                lengthKey: _a.id,
                onSize: widget.onSize);
          }
          if (d.url != null) {
            // The same picture the card measured, so the stack and the
            // grid share one load.
            return ColoredBox(
              color: AppColors.surface2,
              child: Image(
                key: const ValueKey('preview-image'),
                image: _imageOf(widget.client, _a, d.url!),
                fit: BoxFit.cover,
                alignment: _alignOf(_a),
                width: double.infinity,
                height: double.infinity,
                gaplessPlayback: true,
                frameBuilder: (context, child, frame, sync) =>
                    frame == null && !sync ? _loading() : child,
                errorBuilder: (_, __, ___) =>
                    ColoredBox(color: AppColors.surface2),
              ),
            );
          }
          return ArtifactTextPreview(
              kind: _a.kind, text: d.text ?? '', small: widget.small);
        },
      );
}

/// How much of a document, code or table a preview reads.
const int kPreviewChars = 2400;

/// Marks a preview's text that was cut at [kPreviewChars].
const String kCutMark = '\u0000cut';

Widget _loading() => ColoredBox(
      key: const ValueKey('preview-loading'),
      color: AppColors.surface2,
      child: Center(child: Spinner(size: 16)),
    );

/// A document's, code's or table's first lines or rows, small, as a sheet.
class ArtifactTextPreview extends StatelessWidget {
  const ArtifactTextPreview(
      {super.key, required this.kind, required this.text, this.small = false});
  final String kind;
  final String text;
  final bool small;

  bool get _cutShort => text.endsWith(kCutMark);
  String get _text =>
      _cutShort ? text.substring(0, text.length - kCutMark.length) : text;

  @override
  Widget build(BuildContext context) => ColoredBox(
        key: ValueKey('preview-$kind'),
        color: AppColors.surface2,
        // A wide table or a long line fades out at the right edge rather
        // than stopping partway through a letter.
        child: ShaderMask(
          blendMode: BlendMode.dstIn,
          shaderCallback: (r) {
            final fade = small ? 22.0 : 34.0;
            final from = r.width <= fade ? 0.0 : (r.width - fade) / r.width;
            return LinearGradient(
                colors: const [Color(0xFFFFFFFF), Color(0x00FFFFFF)],
                stops: [from, 1]).createShader(r);
          },
          child: Padding(
            padding: EdgeInsets.fromLTRB(
                small ? 8 : 18, small ? 7 : 14, small ? 8 : 18, small ? 6 : 12),
            // Ends at the last whole line, so the edge never halves a line.
            child: LineFitClip(
              headings: kind == 'csv' || kind == 'code'
                  ? const {}
                  : _headingStyles(context),
              child: switch (kind) {
                'csv' => _table(),
                'code' => _lines(
                    mono(small ? 7 : 11.5, height: 1.5, color: AppColors.fg2)),
                _ => _document(context),
              },
            ),
          ),
        ),
      );

  List<String> get _rawLines =>
      _text.replaceAll('\r', '').split('\n').take(40).toList();

  Widget _lines(TextStyle style) => Text(_rawLines.join('\n').trimRight(),
      softWrap: false, overflow: TextOverflow.clip, style: style);

  /// The document drawn as the chat draws Markdown, small: headings, lists,
  /// bold, links, quotes, code and tables. Links don't open; a tap anywhere
  /// opens the file.
  TextStyle _head(double big, double little) => sans(small ? little : big,
      height: 1.3, weight: W.label, color: AppColors.fg1);

  Set<TextStyle> _headingStyles(BuildContext context) => {
        for (final (big, little) in const [
          (16.0, 9.5),
          (14.0, 9.0),
          (13.0, 8.5),
          (12.5, 8.0)
        ])
          _head(big, little)
      };

  Widget _document(BuildContext context) {
    final body = sans(small ? 8 : 12.5, height: 1.45, color: AppColors.fg2);
    final strong =
        body.copyWith(color: AppColors.fg1, fontWeight: weightFor(W.strong));
    final head = _head;
    final code = mono(small ? 7 : 11, height: 1.45, color: AppColors.fg2);
    final line = AppColors.fg3.withValues(alpha: .22);
    final sheet = markdownStyle(context).copyWith(
      p: body,
      listBullet: body,
      strong: strong,
      em: body.copyWith(fontStyle: FontStyle.italic),
      del: body.copyWith(decoration: TextDecoration.lineThrough),
      a: body.copyWith(color: AppColors.accent),
      h1: head(16, 9.5),
      h2: head(14, 9),
      h3: head(13, 8.5),
      h4: head(12.5, 8),
      h5: head(12.5, 8),
      h6: head(12.5, 8),
      h1Padding: EdgeInsets.zero,
      h2Padding: EdgeInsets.only(top: small ? 2 : 4),
      h3Padding: EdgeInsets.only(top: small ? 1 : 3),
      pPadding: EdgeInsets.zero,
      blockSpacing: small ? 3 : 7,
      listIndent: small ? 10 : 18,
      code: code,
      codeblockPadding: EdgeInsets.all(small ? 4 : 8),
      codeblockDecoration: BoxDecoration(
          color: AppColors.fg1.withValues(alpha: .05),
          borderRadius: BorderRadius.circular(small ? 4 : 6)),
      blockquote: body,
      blockquotePadding: EdgeInsets.only(left: small ? 6 : 10),
      blockquoteDecoration: BoxDecoration(
          border:
              Border(left: BorderSide(color: line, width: small ? 1.5 : 2))),
      tableHead: strong.copyWith(fontSize: small ? 7.5 : 12),
      tableBody: body.copyWith(fontSize: small ? 7.5 : 12),
      tableHeadAlign: TextAlign.left,
      tableBorder: TableBorder(
          horizontalInside: BorderSide(color: line),
          bottom: BorderSide(color: line),
          top: BorderSide(color: line)),
      tableCellsPadding: EdgeInsets.symmetric(
          horizontal: small ? 3 : 6, vertical: small ? 1.5 : 4),
      // A table keeps its columns and runs on past the edge, clipped there.
      tableColumnWidth: const IntrinsicColumnWidth(),
      tableScrollbarThumbVisibility: false,
      horizontalRuleDecoration:
          BoxDecoration(border: Border(top: BorderSide(color: line))),
    );
    return IgnorePointer(
      child: ScrollConfiguration(
        behavior: const _NoBars(),
        child: MarkdownBody(
          data: shortenTableCells(previewMarkdown(_text, cutShort: _cutShort)),
          styleSheet: sheet,
          softLineBreak: true,
          extensionSet: md.ExtensionSet.gitHubFlavored,
          // Pictures in a document aren't fetched for a preview.
          imageBuilder: (_, __, alt) => const SizedBox.shrink(),
        ),
      ),
    );
  }

  /// The first rows as a small table, the header row brighter.
  Widget _table() {
    final rows = [
      for (final l in _rawLines.take(9))
        if (l.trim().isNotEmpty) _cells(l).take(small ? 3 : 4).toList()
    ];
    if (rows.isEmpty) return const SizedBox.shrink();
    final cols = rows.map((r) => r.length).reduce((a, b) => a > b ? a : b);
    final size = small ? 7.5 : 12.0;
    return Table(
      defaultColumnWidth: const FlexColumnWidth(),
      border: TableBorder(
          horizontalInside:
              BorderSide(color: AppColors.fg3.withValues(alpha: .18))),
      children: [
        for (final (i, r) in rows.indexed)
          TableRow(children: [
            for (var c = 0; c < cols; c++)
              Padding(
                padding: EdgeInsets.symmetric(vertical: small ? 2 : 5),
                child: Text(c < r.length ? r[c] : '',
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                    style: sans(size,
                        height: 1.3,
                        tabular: true,
                        weight: i == 0 ? W.label : null,
                        color: i == 0 ? AppColors.fg1 : AppColors.fg2)),
              ),
          ]),
      ],
    );
  }

  static List<String> _cells(String line) {
    final out = <String>[];
    final b = StringBuffer();
    var quoted = false;
    for (final ch in line.split('')) {
      if (ch == '"') {
        quoted = !quoted;
      } else if (ch == ',' && !quoted) {
        out.add(b.toString().trim());
        b.clear();
      } else {
        b.write(ch);
      }
    }
    out.add(b.toString().trim());
    return out;
  }
}

/// No scrollbar on a preview's table, which runs past the tile's edge.
class _NoBars extends ScrollBehavior {
  const _NoBars();
  @override
  Widget buildScrollbar(
          BuildContext context, Widget child, ScrollableDetails details) =>
      child;
}

/// An artifact with no preview among ones with previews: its kind, large
/// and quiet, in the middle of a plain sheet.
class _KindSheet extends StatelessWidget {
  const _KindSheet(
      {super.key,
      required this.artifact,
      this.small = false,
      this.failed = false});
  final StackArtifact artifact;
  final bool small;

  /// Its preview would not load: say so, rather than only its kind.
  final bool failed;

  @override
  Widget build(BuildContext context) => ColoredBox(
        color: AppColors.surface2,
        child: Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            AppIcon(artifactIcon(artifact.kind),
                size: small ? 18 : 30, color: AppColors.fg3),
            SizedBox(height: small ? 4 : 10),
            Text(
                failed && !small
                    ? artifact.kind == 'image' || artifact.kind == 'svg'
                        ? 'The picture didn\u2019t load'
                        : 'The preview didn\u2019t load'
                    : artifactKindLabel(artifact.kind),
                style: sans(small ? 10 : 13, color: AppColors.fg3)),
          ]),
        ),
      );
}

/// An artifact with no preview: its icon, name, kind and version on one
/// small card, like a link.
class ArtifactPlainCard extends StatelessWidget {
  const ArtifactPlainCard(
      {super.key, required this.artifact, this.small = false});
  final StackArtifact artifact;
  final bool small;

  @override
  Widget build(BuildContext context) {
    final a = artifact;
    final kind = kindLine(a);
    return ColoredBox(
      color: AppColors.surface2,
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: small ? 8 : 14),
        child: Row(children: [
          AppIcon(artifactIcon(a.kind),
              size: small ? 14 : 17, color: AppColors.fg2),
          SizedBox(width: small ? 8 : 12),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(a.title,
                    key: const ValueKey('plain-name'),
                    maxLines: small ? 2 : 1,
                    overflow: TextOverflow.ellipsis,
                    style: sans(small ? 11 : 13.5,
                        height: 1.3, color: AppColors.fg1)),
                if (!small)
                  Text(kind,
                      maxLines: 1,
                      style: sans(12, height: 1.35, color: AppColors.fg3)),
              ],
            ),
          ),
          if (!small) ...[
            const SizedBox(width: 8),
            AppIcon('chevron-right', size: 14, color: AppColors.fg3),
          ],
        ]),
      ),
    );
  }
}

/// The phone's way to show what an agent shared: one picture or artifact
/// fills the message width with large rounded corners and a thin outline;
/// several sit in one row of rounded tiles you swipe sideways, the next one
/// peeking in at the edge. No frame and no name under a picture. A document,
/// code or table keeps its name in a small label on the tile; something with
/// no preview is its icon and name.
class PhoneArtifactRow extends StatefulWidget {
  const PhoneArtifactRow({
    super.key,
    required this.client,
    required this.items,
    required this.artifacts,
    required this.onOpenFile,
  });

  final DaemonClient client;
  final List<StackItem> items;
  final Map<String, StackArtifact> artifacts;
  final void Function(StackItem item) onOpenFile;

  @override
  State<PhoneArtifactRow> createState() => _PhoneArtifactRowState();
}

/// The corners of a phone tile.
const double kPhoneTileRadius = 20;

class _PhoneArtifactRowState extends State<PhoneArtifactRow> {
  final _sizes = <String, Size>{};

  @override
  void initState() {
    super.initState();
    _readEntries();
  }

  @override
  void didUpdateWidget(PhoneArtifactRow old) {
    super.didUpdateWidget(old);
    _readEntries();
  }

  void _readEntries() {
    for (final a in widget.artifacts.values) {
      readArtifactEntry(
          widget.client, a, () => _soon(this, () => setState(() {})));
    }
  }

  bool _plain(StackItem item) {
    final a = widget.artifacts[item.path];
    if (a == null) return mediaKindOf(item.path) != MediaKind.image;
    return !_withPreview.contains(effectiveKind(a)) ||
        _noPreview.contains(item.path);
  }

  /// Documents whose preview opens with a heading, which shows their name.
  final _headed = <String>{};

  /// Code and tables show no name of their own, so their tile carries it; a
  /// document carries it only when its text doesn't open with a heading.
  bool _needsName(StackItem item) {
    if (_picture(item) || _plain(item)) return false;
    final a = widget.artifacts[item.path];
    if (a?.kind == 'markdown') {
      final t = _texts[item.path];
      return t != null && !_headed.contains(item.path);
    }
    return true;
  }

  final _texts = <String, String>{};

  void _read(StackItem item, String text) {
    if (_texts[item.path] == text) return;
    final first = text
        .split('\n')
        .map((l) => l.trim())
        .firstWhere((l) => l.isNotEmpty, orElse: () => '');
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      setState(() {
        _texts[item.path] = text;
        if (first.startsWith('#')) _headed.add(item.path);
      });
    });
  }

  bool _picture(StackItem item) {
    final a = widget.artifacts[item.path];
    if (a == null) return mediaKindOf(item.path) == MediaKind.image;
    // A canvas's frame shows its own heading, so it needs no name either.
    // A video keeps its name, since its tile may show only a play button.
    return const {'image', 'svg', 'canvas'}.contains(effectiveKind(a)) &&
        !_noPreview.contains(item.path);
  }

  void _lost(StackItem item) {
    if (!_noPreview.add(item.path)) return;
    _soon(this, () => setState(() {}));
  }

  void _sized(StackItem item, Size s) {
    if (_sizes[item.path] == s) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() => _sizes[item.path] = s);
    });
  }

  void _open(StackItem item) {
    final a = widget.artifacts[item.path];
    if (a == null) return widget.onOpenFile(item);
    openStackArtifact(context, widget.client, a);
  }

  String _name(StackItem item) =>
      widget.artifacts[item.path]?.title ??
      (item.caption.trim().isNotEmpty
          ? item.caption.trim()
          : baseName(item.path));

  Widget _cover(StackItem item, {required bool small}) {
    final a = widget.artifacts[item.path];
    if (a == null) {
      if (mediaKindOf(item.path) == MediaKind.image) {
        return Image(
          image: widget.client.imageProvider(item.path),
          fit: BoxFit.cover,
          width: double.infinity,
          height: double.infinity,
          frameBuilder: (context, child, frame, sync) {
            if (frame != null || sync) return child;
            return _loading();
          },
          errorBuilder: (_, __, ___) =>
              _PhonePlain(icon: 'image', name: _name(item), kind: 'Picture'),
        );
      }
      return _PhonePlain(icon: 'file', name: _name(item), kind: 'File');
    }
    if (_plain(item)) {
      return _PhonePlain(
          icon: a.kind == 'canvas' ? 'grid' : artifactIcon(effectiveKind(a)),
          name: a.title,
          kind: kindLine(_withKind(a)));
    }
    if (a.kind == 'canvas') {
      return _canvasCover(widget.client, a,
          key: ValueKey('phone cover ${item.path}'),
          onSize: (s) => _sized(item, s),
          onLost: () => _lost(item));
    }
    return _ArtifactCover(
        key: ValueKey('phone cover ${item.path}'),
        client: widget.client,
        artifact: _withKind(a),
        small: small,
        onSize: (s) => _sized(item, s),
        onText: (t) => _read(item, t),
        onLost: () => _lost(item));
  }

  /// A tile: the preview with large rounded corners and a thin outline, and
  /// for a document, code or table its name in a small label.
  Widget _tile(StackItem item, {required bool small}) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final named = _needsName(item);
    return Semantics(
      button: true,
      label: _name(item),
      child: GestureDetector(
        onTap: () => _open(item),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(kPhoneTileRadius),
          child: DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(kPhoneTileRadius),
              border: Border.all(
                  color: AppColors.fg1.withValues(alpha: dark ? .12 : .10),
                  width: 1),
            ),
            // A name, where the preview doesn't show one, sits on its own
            // strip under the preview, so it never covers the text.
            child: Column(children: [
              Expanded(
                child: Stack(fit: StackFit.expand, children: [
                  ColoredBox(color: AppColors.surface2),
                  ExcludeSemantics(child: _cover(item, small: small)),
                ]),
              ),
              if (named)
                Container(
                  key: const ValueKey('phone-tile-name'),
                  height: small ? 24 : 30,
                  width: double.infinity,
                  alignment: Alignment.centerLeft,
                  padding: EdgeInsets.symmetric(horizontal: small ? 10 : 14),
                  decoration: BoxDecoration(
                    color: AppColors.surface2,
                    border: Border(
                        top: BorderSide(
                            color: AppColors.fg1
                                .withValues(alpha: dark ? .08 : .07))),
                  ),
                  child: ValueListenableBuilder(
                    valueListenable: videoLengths,
                    builder: (context, lengths, _) {
                      final a = widget.artifacts[item.path];
                      final length = a != null && effectiveKind(a) == 'video'
                          ? lengths[a.id]
                          : null;
                      return Text(
                          length == null
                              ? _name(item)
                              : '${_name(item)}  \u00b7  ${videoClock(length)}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: sans(small ? 10.5 : 12,
                              height: 1.2, color: AppColors.fg3));
                    },
                  ),
                ),
            ]),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, c) {
        final w = c.maxWidth;
        final items = widget.items;
        if (items.length == 1) {
          final item = items.first;
          if (_plain(item)) {
            return SizedBox(
                key: const ValueKey('phone-one-plain'),
                width: w,
                height: 64,
                child: _tile(item, small: false));
          }
          // A picture at its own shape; a text preview as a page.
          // A web page's picture has the browser window's shape.
          final s = _sizes[item.path];
          final ratio = s == null || s.isEmpty ? 4 / 3 : s.width / s.height;
          final h = (w / ratio).clamp(120.0, w * 1.25);
          return SizedBox(
              key: const ValueKey('phone-one'),
              width: w,
              height: h,
              child: _tile(item, small: false));
        }
        const gap = 8.0;
        final tileW = ((w - gap * 2) / 2.25).floorToDouble();
        final tileH = (tileW * 1.03).roundToDouble();
        return SizedBox(
          key: const ValueKey('phone-row'),
          height: tileH,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            clipBehavior: Clip.none,
            itemCount: items.length,
            separatorBuilder: (_, __) => const SizedBox(width: gap),
            itemBuilder: (_, i) => SizedBox(
                width: tileW,
                height: tileH,
                child: _tile(items[i], small: true)),
          ),
        );
      });
}

/// A phone tile with no preview: its icon, name and kind.
class _PhonePlain extends StatelessWidget {
  const _PhonePlain(
      {required this.icon, required this.name, required this.kind});
  final String icon;
  final String name;
  final String kind;

  @override
  Widget build(BuildContext context) => ColoredBox(
        color: AppColors.surface2,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Row(children: [
            AppIcon(icon, size: 18, color: AppColors.fg2),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(name,
                      key: const ValueKey('plain-name'),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: sans(14, height: 1.3, color: AppColors.fg1)),
                  Text(kind,
                      maxLines: 1,
                      style: sans(12, height: 1.35, color: AppColors.fg3)),
                ],
              ),
            ),
          ]),
        ),
      );
}
