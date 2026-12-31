import 'package:flutter/material.dart';

import '../../api.dart';
import '../../desk_tokens.dart';
import '../../screens/artifact_viewer.dart'
    show ArtifactImage, artifactIcon, artifactKindLabel, openArtifact;
import '../../theme.dart';
import '../../widgets.dart';
import 'picture_stack.dart';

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

/// The stack's item for an artifact: a path no file has, which only the
/// artifact cover reads.
StackItem stackItemOf(StackArtifact a) =>
    (path: '$_prefix${a.session}/${a.id}@${a.version}', caption: a.title);

/// Pictures, pages, documents and other artifacts sent one after another, as
/// one stack: the same arrows, count and grid as the picture stack, a real
/// preview on the front card where the artifact has one, and a plain sheet
/// with its name where it does not. Files on the machine may sit in the same
/// stack, in the order they came.
class ArtifactStack extends StatelessWidget {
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
  Widget build(BuildContext context) => PictureStack(
        client: client,
        items: items,
        onOpen: (item) {
          final a = artifacts[item.path];
          if (a == null) return onOpenFile(item);
          openArtifact(context,
              client: client, session: a.session, id: a.id, version: a.version);
        },
        onDownload: onDownload == null
            ? null
            : (item) {
                if (!artifacts.containsKey(item.path)) onDownload!(item);
              },
        cover: (item, small) {
          final a = artifacts[item.path];
          return a == null
              ? null
              : _ArtifactCover(
                  key: ValueKey('cover ${item.path}'),
                  client: client,
                  artifact: a,
                  small: small);
        },
        meta: (item) {
          final a = artifacts[item.path];
          return a == null
              ? ''
              : '${artifactKindLabel(a.kind)} \u00b7 v${a.version}';
        },
      );
}

/// What each artifact's preview turned out to be, kept for the session, so
/// scrolling back or flipping never loads it again.
final _previews = <String, Future<({String? url, String? text})?>>{};

class _ArtifactCover extends StatefulWidget {
  const _ArtifactCover(
      {super.key,
      required this.client,
      required this.artifact,
      required this.small});
  final DaemonClient client;
  final StackArtifact artifact;
  final bool small;

  @override
  State<_ArtifactCover> createState() => _ArtifactCoverState();
}

class _ArtifactCoverState extends State<_ArtifactCover> {
  /// Kinds that give a real preview without running anything: a picture,
  /// or text drawn as text. A web page would need its scripts run, or a
  /// still made by the service, so it shows the plain sheet.
  static const _withPreview = {'image', 'svg', 'markdown', 'code', 'csv'};

  Future<({String? url, String? text})?>? _preview;

  StackArtifact get _a => widget.artifact;

  @override
  void initState() {
    super.initState();
    if (_withPreview.contains(_a.kind)) {
      _preview =
          _previews.putIfAbsent('${_a.session}/${_a.id}@${_a.version}', _load);
    }
  }

  Future<({String? url, String? text})?> _load() async {
    final all = await widget.client.artifacts(_a.session);
    final info = all.where((x) => x.id == _a.id).firstOrNull;
    final v = info?.version(_a.version) ?? info?.latest;
    if (v == null) return null;
    if (_a.kind == 'image' || _a.kind == 'svg') return (url: v.url, text: null);
    final text = await widget.client.artifactText(v.url);
    return (url: null, text: text.length > 900 ? text.substring(0, 900) : text);
  }

  @override
  Widget build(BuildContext context) {
    final f = _preview;
    if (f == null) return _sheet();
    return FutureBuilder(
      future: f,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return ColoredBox(color: Desk.cardFill);
        }
        final d = snap.data;
        if (snap.hasError || d == null) return _sheet();
        if (d.url != null) {
          return ColoredBox(
            color: AppColors.surface2,
            child: ArtifactImage(
                client: widget.client,
                url: d.url!,
                fit: BoxFit.contain,
                fallback: _sheet()),
          );
        }
        return _text(d.text ?? '');
      },
    );
  }

  /// A page of the document's own words, small, as a printed sheet.
  Widget _text(String text) {
    final code = _a.kind == 'code' || _a.kind == 'csv';
    return ColoredBox(
      color: AppColors.surface2,
      child: Padding(
        padding: EdgeInsets.all(widget.small ? 8 : 16),
        child: ClipRect(
          child: OverflowBox(
            alignment: Alignment.topLeft,
            maxHeight: double.infinity,
            child: Text(
              text.trim(),
              style: code
                  ? mono(widget.small ? 7 : 11,
                      height: 1.45, color: AppColors.fg2)
                  : sans(widget.small ? 8 : 12.5,
                      height: 1.45, color: AppColors.fg2),
            ),
          ),
        ),
      ),
    );
  }

  /// No preview: its kind and name on a plain sheet.
  Widget _sheet() => ColoredBox(
        color: AppColors.surface2,
        child: Padding(
          padding: EdgeInsets.all(widget.small ? 8 : 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                AppIcon(artifactIcon(_a.kind),
                    size: widget.small ? 11 : 14, color: AppColors.fg3),
                const SizedBox(width: 6),
                Text(artifactKindLabel(_a.kind),
                    style: sans(widget.small ? 10 : 11,
                        height: 1.2, color: AppColors.fg3)),
              ]),
              const Spacer(),
              Text(_a.title,
                  maxLines: widget.small ? 2 : 3,
                  overflow: TextOverflow.ellipsis,
                  style: sans(widget.small ? 11 : 16,
                      height: 1.3, color: AppColors.fg1)),
            ],
          ),
        ),
      );
}
