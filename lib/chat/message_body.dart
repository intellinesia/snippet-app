import 'package:flutter/material.dart';
import 'draft_sink.dart';
import 'package:flutter/services.dart';
import 'package:markdown/markdown.dart' as md;

import '../desk/reader/density.dart' show kCentredGap;
import '../api.dart';
import '../canvas/canvas_link.dart';
import '../desk/reader/reader_markdown.dart';
import '../canvas/artifact_link_card.dart' show linkCardFor, linkCardsFor;
import '../media_views.dart';
import '../message_reactions.dart';
import '../plain_text.dart';
import '../platform.dart';
import '../theme.dart';
import '../widgets.dart';
import 'chat_style.dart';
import 'desktop_rich_cards.dart';
import 'fold_card.dart';
import 'open_cards.dart';
import 'signal_row.dart' show agentDisplayName;
import 'inline_refs.dart';
import 'item_reader.dart';
import 'message_items.dart' show hasAttachedItem;
import 'link_preview.dart';
export 'link_preview.dart'
    show LinkPreviewData, LinkPreviewLoader, linkPreviewLoader, linkPreviewClient;
import 'model/thread_item.dart' show ForwardedQuote;

final _standaloneUrlRe =
    RegExp(r'^(?:<(https?://[^\s<>]+)>|(https?://[^\s<>]+))$');
final _linkedInActivityRe =
    RegExp(r'-activity-\d+(?:-[A-Za-z0-9_]+)?$', caseSensitive: false);

String _decodeSegment(String raw) {
  try {
    return Uri.decodeComponent(raw);
  } catch (_) {
    return raw;
  }
}

String _humaniseSlug(String raw) => raw
    .replaceAll(RegExp(r'[-_]+'), ' ')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

/// Host and human-readable title derived from a standalone link URL.
({String host, String title}) describeLinkUrl(Uri uri) {
  var host = uri.host.toLowerCase();
  if (host.startsWith('www.')) host = host.substring(4);
  final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
  if ((host == 'linkedin.com' || host.endsWith('.linkedin.com')) &&
      segments.length >= 2 &&
      segments[0] == 'posts') {
    final rawSlug = _decodeSegment(segments[1]);
    final stripped = rawSlug.replaceFirst(_linkedInActivityRe, '');
    final underscore = stripped.indexOf('_');
    if (underscore > 0) {
      final author = _humaniseSlug(stripped.substring(0, underscore));
      final slug = _humaniseSlug(stripped.substring(underscore + 1));
      if (author.isNotEmpty && slug.isNotEmpty) {
        return (host: host, title: '$author · $slug');
      }
      if (author.isNotEmpty) return (host: host, title: author);
    } else {
      final fallback = _humaniseSlug(stripped);
      if (fallback.isNotEmpty) return (host: host, title: fallback);
    }
  }
  if (segments.isNotEmpty) {
    final last = _humaniseSlug(_decodeSegment(segments.last));
    if (last.isNotEmpty) return (host: host, title: last);
  }
  return (host: host, title: host);
}

sealed class _BodySegment {}

class _MarkdownSegment extends _BodySegment {
  _MarkdownSegment(this.text);
  final String text;
}

class _LinkSegment extends _BodySegment {
  _LinkSegment(this.url, this.uri);
  final String url;
  final Uri uri;
}

class _CanvasSegment extends _BodySegment {
  _CanvasSegment(this.card);
  final CanvasMarkdownSegment card;
}

/// Segments in runs: each canvas or artifact link run is one group, every
/// other segment a group of its own.
List<List<_BodySegment>> _runs(List<_BodySegment> segs) {
  final out = <List<_BodySegment>>[];
  for (final s in segs) {
    if (s is _CanvasSegment &&
        out.isNotEmpty &&
        out.last.first is _CanvasSegment) {
      out.last.add(s);
    } else {
      out.add([s]);
    }
  }
  return out;
}

List<_BodySegment> _splitBodySegments(String shown) {
  final unwrapped = unwrapCodedLinks(shown);
  final canvasSegs = splitCanvasMarkdown(unwrapped);
  final out = <_BodySegment>[];

  for (final seg in canvasSegs) {
    switch (seg) {
      case CanvasCardSegment() || ArtifactCardSegment():
        out.add(_CanvasSegment(seg));
      case CanvasTextSegment(:final text):
        final mdLines = <String>[];
        var inFence = false;

        void flushMd() {
          if (mdLines.isEmpty) return;
          final chunk = mdLines.join('\n').trim();
          mdLines.clear();
          if (chunk.isNotEmpty) out.add(_MarkdownSegment(chunk));
        }

        for (final line in text.split('\n')) {
          final trimmed = line.trim();
          if (trimmed.startsWith('```') || trimmed.startsWith('~~~')) {
            inFence = !inFence;
            mdLines.add(line);
            continue;
          }
          if (!inFence) {
            final m = _standaloneUrlRe.firstMatch(trimmed);
            if (m != null) {
              final url = (m.group(1) ?? m.group(2))!;
              final uri = Uri.tryParse(url);
              if (uri != null &&
                  (uri.scheme == 'http' || uri.scheme == 'https') &&
                  uri.host.isNotEmpty) {
                flushMd();
                out.add(_LinkSegment(url, uri));
                continue;
              }
            }
          }
          mdLines.add(line);
        }
        flushMd();
    }
  }
  return out;
}

String _blockquotePlainText(md.Node node) {
  if (node is md.Text) return node.text;
  if (node is! md.Element) return node.textContent;
  if (node.tag == 'br') return '\n';
  final children = node.children;
  if (children == null || children.isEmpty) return '';
  if (node.tag == 'blockquote' || node.tag == 'ul' || node.tag == 'ol') {
    final sep = node.tag == 'blockquote' ? '\n\n' : '\n';
    return [for (final c in children) _blockquotePlainText(c)]
        .where((s) => s.isNotEmpty)
        .join(sep);
  }
  if (node.tag == 'li') {
    return '- ${children.map(_blockquotePlainText).join()}';
  }
  return children.map(_blockquotePlainText).join();
}

Widget _phoneListBullet(MarkdownBulletParameters parameters) {
  if (!kMobile) return readerBullet(parameters);
  if (parameters.style == BulletStyle.unorderedList) {
    // A glyph, not a drawn dot: list rows align on the text baseline, and a
    // box with no baseline gets pinned to the top of the row.
    return Text('•',
        textAlign: TextAlign.center,
        style: sans(ChatColors.fontSize, height: 1.3, color: AppColors.fg2));
  }
  return Text('${parameters.index + 1}.',
      textAlign: TextAlign.right, style: sans(15, color: AppColors.fg2));
}

// Older senders have no structured draft flag. Preserve the deliberately
// labeled, standalone draft format, not ordinary quoted text in a message.
bool _legacyLabeledDraft(String text) {
  final lines = text.trim().split('\n');
  if (lines.length < 2) return false;
  final label = lines.first.trim().toLowerCase();
  if (!const {
    'draft:',
    'draft message:',
    'here is your draft:',
    "here's your draft:"
  }.contains(label)) {
    return false;
  }
  final quote = lines.skip(1).map((l) => l.trim()).where((l) => l.isNotEmpty);
  return quote.isNotEmpty && quote.every((l) => l.startsWith('>'));
}

/// Renders markdown blockquotes in chat bubbles as copyable draft cards.
class DraftBlockBuilder extends MarkdownElementBuilder {
  DraftBlockBuilder({required this.mine});

  final bool mine;

  @override
  bool isBlockElement() => true;

  @override
  Widget? visitElementAfterWithContext(BuildContext context, md.Element element,
      TextStyle? preferredStyle, TextStyle? parentStyle) {
    final plain = _blockquotePlainText(element).trim();
    if (plain.isEmpty) return null;
    return _DraftCard(text: plain, mine: mine);
  }
}

class _DraftCard extends StatefulWidget {
  const _DraftCard({required this.text, required this.mine});

  final String text;
  final bool mine;

  @override
  State<_DraftCard> createState() => _DraftCardState();
}

class _DraftCardState extends State<_DraftCard> {
  bool _dismissed = false;

  String get text => widget.text;
  bool get mine => widget.mine;

  Widget _phone() => Container(
        width: double.infinity,
        margin: EdgeInsets.symmetric(vertical: S.s4),
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
            color: AppColors.surface1, borderRadius: BorderRadius.circular(8)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Draft message',
                style: sans(13, weight: FontWeight.w500, color: AppColors.fg1)),
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              height: 126,
              padding: const EdgeInsets.all(8),
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                color: AppColors.surface2,
                borderRadius: BorderRadius.circular(6),
              ),
              child: SingleChildScrollView(
                child: Text(text,
                    style: sans(15, height: 1.4, color: AppColors.fg1)),
              ),
            ),
            const SizedBox(height: 12),
            Row(children: [
              SizedBox(
                width: 72,
                child: DesktopRichButton('Copy',
                    variant: DesktopRichButtonVariant.secondary,
                    parentSurface: 1, onTap: () {
                  Clipboard.setData(ClipboardData(text: text));
                  toast(context, 'Copied');
                }),
              ),
              const SizedBox(width: 8),
              DesktopRichButton('Use draft', parentSurface: 1, onTap: () {
                if (!DraftSink.use(text)) {
                  Clipboard.setData(ClipboardData(text: text));
                  toast(context, 'Draft copied');
                }
              }),
            ]),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    if (_dismissed) return const SizedBox.shrink();
    if (kMobile) return _phone();
    return Padding(
      padding: EdgeInsets.symmetric(vertical: S.s4),
      child: DesktopDraftBlock(
        text: text,
        onUse: () {
          if (!DraftSink.use(text)) {
            Clipboard.setData(ClipboardData(text: text));
            toast(context, 'Copied');
          }
        },
        onDismiss: () => setState(() => _dismissed = true),
      ),
    );
  }
}

class _LinkCard extends StatefulWidget {
  const _LinkCard({required this.url, required this.uri});

  final String url;
  final Uri uri;

  @override
  State<_LinkCard> createState() => _LinkCardState();
}

class _LinkCardState extends State<_LinkCard> {
  LinkPreviewData? _data;
  bool _loading = false;
  bool _failed = false;
  int _seq = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(_LinkCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url) _load();
  }

  Future<void> _load() async {
    final loader = linkPreviewLoader;
    // No machine to ask: the card keeps its link-derived look.
    if (loader == null || linkPreviewClient == null) return;
    final seq = ++_seq;
    setState(() {
      _loading = true;
      _failed = false;
      _data = null;
    });
    try {
      final data = await loader(widget.uri);
      if (!mounted || seq != _seq) return;
      // A site that gave nothing keeps the plain, link-derived card.
      setState(() {
        _data = data;
        _loading = false;
      });
    } catch (_) {
      if (!mounted || seq != _seq) return;
      setState(() {
        _loading = false;
        _failed = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    final info = describeLinkUrl(widget.uri);
    if (!kMobile) {
      final d = _data;
      return Padding(
        padding: EdgeInsets.symmetric(vertical: S.s4),
        child: DesktopLinkPreviewCard(
          url: widget.url,
          // A site that gave nothing keeps the plain domain card.
          title: d?.title.isNotEmpty == true ? d!.title : info.title,
          host: d?.site.isNotEmpty == true ? d!.site : info.host,
          snippet: d?.snippet ?? '',
          image: d?.image,
          state: _loading
              ? DesktopLinkPreviewState.loading
              : DesktopLinkPreviewState.ready,
          onTap: () => openMarkdownLink(widget.url, context),
        ),
      );
    }
    if (_loading) return _loadingCard();
    if (_failed) return _failedCard(info);
    return _readyCard(info);
  }

  String get _hostPath {
    final path = widget.uri.path.replaceAll(RegExp(r'^/+'), '');
    return path.isEmpty ? widget.uri.host : '${widget.uri.host}/$path';
  }

  Widget _shell({required double height, required Widget child}) => Container(
        width: double.infinity,
        height: height,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: AppColors.surface1,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: () => openMarkdownLink(widget.url, context),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
              child: child,
            ),
          ),
        ),
      );

  Widget _loadingCard() {
    Widget bar(double w, double h) => Container(
          width: w,
          height: h,
          decoration: BoxDecoration(
            color: AppColors.surface2,
            borderRadius: BorderRadius.circular(3),
          ),
        );
    return _shell(
      height: 92,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: AppColors.surface2,
              borderRadius: BorderRadius.circular(6),
            ),
          ),
          const SizedBox(width: 12),
          Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            bar(180.5, 10),
            const SizedBox(height: 8),
            bar(212.7, 8),
          ]),
        ]),
        const Spacer(),
        Text('Fetching preview for $_hostPath',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: sans(12, color: AppColors.fg3)),
      ]),
    );
  }

  Widget _failedCard(({String host, String title}) info) => _shell(
        height: 96,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            AppIcon('link', size: 14, color: AppColors.fg2),
            const SizedBox(width: 8),
            Expanded(
              child: Text(_hostPath,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: sans(13, color: AppColors.fg1)),
            ),
          ]),
          const SizedBox(height: 8),
          Row(children: [
            AppIcon('x', size: 12, color: AppColors.fg2),
            const SizedBox(width: 8),
            Expanded(
              child: Text('No preview available',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: sans(13, color: AppColors.fg2)),
            ),
            Material(
              color: AppColors.surface2,
              borderRadius: BorderRadius.circular(6),
              child: InkWell(
                borderRadius: BorderRadius.circular(6),
                onTap: () => openMarkdownLink(widget.url, context),
                child: SizedBox(
                  height: 36,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      AppIcon('external-link', size: 14, color: AppColors.fg1),
                      const SizedBox(width: 4),
                      Text('Open link',
                          style: sans(13,
                              weight: FontWeight.w500, color: AppColors.fg1)),
                    ]),
                  ),
                ),
              ),
            ),
          ]),
        ]),
      );

  Widget _readyCard(({String host, String title}) info) {
    final image = _data?.image;
    if (image != null) return _pictureCard(info, image);
    final title = _data?.title.trim().isNotEmpty == true
        ? _data!.title.trim()
        : info.title;
    final snippet = _data?.snippet.trim().isNotEmpty == true
        ? _data!.snippet.trim()
        : widget.url;
    return _shell(
      height: 146,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          AppIcon('link', size: 14, color: AppColors.fg2),
          const SizedBox(width: 8),
          Expanded(
            child: Text(info.host,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: sans(13, color: AppColors.fg3)),
          ),
        ]),
        const SizedBox(height: 4),
        Text(title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: sans(15,
                weight: FontWeight.w500,
                height: 21 / 15,
                color: AppColors.fg1)),
        const SizedBox(height: 4),
        Expanded(
          child: Align(
            alignment: Alignment.topLeft,
            child: Text(snippet,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: sans(13, height: 18 / 13, color: AppColors.fg2)),
          ),
        ),
      ]),
    );
  }

  /// A kept preview with a picture: the picture on top, then the site,
  /// the title and one line of summary.
  Widget _pictureCard(({String host, String title}) info, Uint8List image) {
    final d = _data!;
    final title = d.title.isNotEmpty ? d.title : info.title;
    final site = d.site.isNotEmpty ? d.site : info.host;
    final w = d.imageWidth, h = d.imageHeight;
    final ratio = (w > 0 && h > 0 ? w / h : 1.91).clamp(1.2, 2.4).toDouble();
    return Container(
      width: double.infinity,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: AppColors.surface1,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: () => openMarkdownLink(widget.url, context),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              AspectRatio(
                aspectRatio: ratio,
                child: Image.memory(image,
                    fit: BoxFit.cover, gaplessPlayback: true),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(site,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: sans(12, color: AppColors.fg3)),
                    const SizedBox(height: 2),
                    Text(title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: sans(15,
                            weight: FontWeight.w500,
                            height: 21 / 15,
                            color: AppColors.fg1)),
                    if (d.snippet.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(d.snippet,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: sans(13,
                              height: 18 / 13, color: AppColors.fg2)),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A forward is embedded context, not a live draft or card: one contained,
/// compact quote with attribution. Links and canvas/artifact markdown inside it
/// stay inline, so embedded cards cannot expand into their full live forms.
class _ForwardedBlock extends StatelessWidget {
  const _ForwardedBlock({
    required this.quote,
    required this.mine,
    required this.styleSheet,
    required this.softLineBreak,
  });

  final ForwardedQuote quote;
  final bool mine;
  final MarkdownStyleSheet styleSheet;
  final bool softLineBreak;

  @override
  Widget build(BuildContext context) {
    final text =
        normalizeLiteralNewlines(hideAttachmentMarkers(quote.text)).trim();
    final attachments = parseSentAttachments(quote.text);
    final from =
        quote.from == 'you' ? quote.from : agentDisplayName(quote.from);
    final gaps = kMobile ? null : ReaderGaps(blocks: 8);
    final words = styleSheet.copyWith(p: FoldCard.bodyStyle);
    return FoldCard(
      id: Object.hash('forward', quote.from, quote.text),
      // The reply arrow, facing the other way.
      lead: Transform.flip(
          flipX: true,
          child: AppIcon('corner-up-left', size: 16, color: AppColors.fg2)),
      name: kMobile
          ? (quote.from == 'you' ? 'You' : from)
          : 'Forwarded from $from',
      kind: quote.place.isEmpty ? '' : 'in a ${quote.place}',
      text: firstWords(text),
      files: attachments.length,
      more: attachments.isNotEmpty || moreThanFirstWords(text),
      body: (context) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (text.isNotEmpty)
            MarkdownBody(
              data: unwrapCodedLinks(text),
              selectable: false,
              softLineBreak: softLineBreak,
              extensionSet: chatMarkdownExtensions,
              inlineSyntaxes: refInlineSyntaxes,
              styleSheet: words,
              builders: <String, MarkdownElementBuilder>{
                'pre': gaps?.pre ?? PreBlockBuilder(),
                ...refBuilders,
              },
              paddingBuilders: gaps?.paddings ?? const {},
              bulletBuilder: _phoneListBullet,
              onTapLink: (txt, href, title) =>
                  openMarkdownLink(href, context, txt),
            ),
          for (final a in attachments) ...[
            const SizedBox(height: 4),
            QuotedReplyLine(
              text: a.name ??
                  (a.path.isEmpty ? 'Attachment' : baseName(a.path)),
              author: a.kind == MediaKind.image ? 'Image' : 'Attachment',
              mine: mine,
            ),
          ],
        ],
      ),
    );
  }
}

/// Whether a message still has visible text or pasted content after its
/// attachment markers are hidden.
bool chatMessageHasTextContent(String body) {
  final (pasted, text) = splitPastedBlocks(body);
  return pasted.isNotEmpty || hideAttachmentMarkers(text).trim().isNotEmpty;
}

/// A chat bubble's content: text as markdown plus sent images, files, voice
/// notes with their transcripts, and pasted blocks.
class ChatMessageBody extends StatelessWidget {
  const ChatMessageBody({
    super.key,
    required this.client,
    required this.body,
    required this.mine,
    this.draft = false,
    this.markdown,
    this.showAttachments = true,
    this.softLineBreak = false,
    this.forwarded,
    this.attachments,
    this.meta,
    this.eventId,
    this.blockGap,
  });

  final DaemonClient client;
  final String body;
  final bool mine;
  final bool draft;

  /// Desktop: the space between paragraphs, 8 in a bubble and 16 elsewhere
  /// unless set.
  final double? blockGap;

  /// The event's `attachments` field; null or empty reads [body] markers.
  final Object? attachments;

  /// The message's items, and the id they are read back with.
  final Object? meta;
  final String? eventId;

  /// Rewrites the visible text before it is rendered, e.g. to bold mentions.
  final String Function(String text)? markdown;

  /// Rows that place media outside the text bubble turn this off and render
  /// [SentAttachmentMedia] themselves.
  final bool showAttachments;

  final bool softLineBreak;

  /// Structured forward origin; [body] is then only the sender's own words.
  final ForwardedQuote? forwarded;

  @override
  Widget build(BuildContext context) {
    final (pasted, text) = splitPastedBlocks(body);
    final shown = normalizeLiteralNewlines(hideAttachmentMarkers(text));
    final attachments = showAttachments
        ? parseSentAttachments(body, field: this.attachments)
        : const <SentAttachment>[];
    final segments =
        shown.isNotEmpty ? _splitBodySegments(shown) : const <_BodySegment>[];
    final textStyle = chatMarkdownStyle(context, mine: mine);
    final showDraft =
        !mine && forwarded == null && (draft || _legacyLabeledDraft(shown));
    final styleSheet = showDraft
        ? textStyle.copyWith(
            blockquotePadding: EdgeInsets.zero,
            blockquoteDecoration: const BoxDecoration(),
          )
        : textStyle;
    Widget prose(String text) {
      final gaps = kMobile
          ? null
          : ReaderGaps(blocks: blockGap ?? (InBubble.of(context) ? 8 : 16));
      return MarkdownBody(
        data: unwrapCodedLinks(markdown?.call(text) ?? text),
        selectable: false,
        softLineBreak: softLineBreak,
        extensionSet: chatMarkdownExtensions,
        inlineSyntaxes: refInlineSyntaxes,
        styleSheet: styleSheet,
        builders: {
          'pre': gaps?.pre ?? PreBlockBuilder(),
          if (showDraft) 'blockquote': DraftBlockBuilder(mine: mine),
          ...refBuilders,
        },
        paddingBuilders: gaps?.paddings ?? const {},
        bulletBuilder: _phoneListBullet,
        onTapLink: (txt, href, title) => openMarkdownLink(href, context, txt),
      );
    }

    Widget? textWidget;
    if (segments.length == 1 && segments.first is _MarkdownSegment) {
      final seg = segments.first as _MarkdownSegment;
      textWidget = prose(seg.text);
    } else if (segments.isNotEmpty) {
      textWidget = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final (i, run) in _runs(segments).indexed) ...[
            if (i > 0)
              SizedBox(
                height: kMobile ? S.s6 : 16,
              ),
            switch (run.first) {
              _MarkdownSegment(:final text) => prose(text),
              _LinkSegment(:final url, :final uri) =>
                _LinkCard(url: url, uri: uri),
              // Shared things one after another: one stack, or one row.
              _CanvasSegment() => linkCardsFor(
                  [for (final c in run) (c as _CanvasSegment).card], client),
            },
          ],
        ],
      );
    }
    final items = MessageItems(
        client: client, meta: meta, ownerId: eventId);
    if (textWidget != null) {
      textWidget = withRefResolver(context, client, textWidget);
      if (items.list.isNotEmpty) {
        textWidget = ItemScope(items: items, child: textWidget);
      }
    }
    final tiles = showAttachments &&
            MessageItemTiles.of(items, filesShown: attachments.isNotEmpty)
                .isNotEmpty
        ? MessageItemTiles(items: items, filesShown: attachments.isNotEmpty)
        : null;
    final styledText = textWidget == null
        ? null
        : (kMobile ? textWidget : MessageSelectionArea(child: textWidget));
    final hasExtras =
        attachments.isNotEmpty || pasted.isNotEmpty || tiles != null;
    final hasOwn = styledText != null || hasExtras;
    Widget content;
    if (!hasExtras) {
      content = styledText ?? const SizedBox.shrink();
    } else {
      content = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (attachments.isNotEmpty) ...[
            SentAttachmentMedia(
              client: client,
              text: body,
              attachments: this.attachments,
              crossAxisAlignment: kMobile && mine
                  ? CrossAxisAlignment.end
                  : CrossAxisAlignment.start,
            ),
            if (styledText != null || pasted.isNotEmpty) SizedBox(height: S.s6),
          ],
          if (styledText != null) styledText,
          for (final block in pasted) ...[
            SizedBox(height: S.s6),
            PastedTextCard(text: block),
          ],
          if (tiles != null) ...[
            // The same room as above a picture anywhere in a message.
            if (styledText != null) const SizedBox(height: kCentredGap),
            tiles,
          ],
        ],
      );
    }
    if (mine) content = KeepOpen(child: content);
    final quote = forwarded;
    if (quote == null) return content;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _ForwardedBlock(
          quote: quote,
          mine: mine,
          styleSheet: chatMarkdownStyle(context, mine: mine),
          softLineBreak: softLineBreak,
        ),
        if (hasOwn) ...[
          SizedBox(height: S.s6),
          content,
        ],
      ],
    );
  }
}

/// One piece of a message split for bubbles: text that goes in a bubble, or
/// a card (artifact, canvas, link) that stands on the canvas between them.
/// A text run of a message split at its cards, handed to `wrapText` so a
/// bubble can size itself to this run rather than the whole message.
class ChatPieceText extends StatelessWidget {
  const ChatPieceText({super.key, required this.text, required this.child});
  final String text;
  final Widget child;
  @override
  Widget build(BuildContext context) => child;
}

sealed class ChatBodyPiece {}

class ChatTextPiece extends ChatBodyPiece {
  ChatTextPiece(this.text);
  final String text;
}

class ChatCardPiece extends ChatBodyPiece {
  ChatCardPiece(this._seg);
  final Object _seg;
}

/// Splits [body] at its cards so each run of text gets its own bubble.
/// Null when there is nothing to split: no card, or a forward or pasted
/// block that has to stay in one bubble.
List<ChatBodyPiece>? chatBodyPieces(String body) {
  final (pasted, text) = splitPastedBlocks(body);
  if (pasted.isNotEmpty) return null;
  final shown = normalizeLiteralNewlines(hideAttachmentMarkers(text));
  if (shown.isEmpty) return null;
  final segs = _splitBodySegments(shown);
  if (!segs.any((s) => s is! _MarkdownSegment)) return null;
  final out = <ChatBodyPiece>[];
  for (final s in segs) {
    if (s is _MarkdownSegment) {
      final last = out.isEmpty ? null : out.last;
      if (last is ChatTextPiece) {
        out[out.length - 1] = ChatTextPiece('${last.text}\n\n${s.text}');
      } else {
        out.add(ChatTextPiece(s.text));
      }
    } else if (s is _CanvasSegment &&
        out.isNotEmpty &&
        out.last is ChatCardPiece &&
        (out.last as ChatCardPiece)._seg is List<_CanvasSegment>) {
      ((out.last as ChatCardPiece)._seg as List<_CanvasSegment>).add(s);
    } else {
      out.add(ChatCardPiece(s is _CanvasSegment ? <_CanvasSegment>[s] : s));
    }
  }
  return out;
}

/// The card for a [ChatCardPiece], on the canvas outside any bubble.
Widget chatCardFor(ChatCardPiece piece, DaemonClient client) =>
    switch (piece._seg) {
      _LinkSegment(:final url, :final uri) => _LinkCard(url: url, uri: uri),
      _CanvasSegment(:final card) => linkCardFor(card, client),
      final List<_CanvasSegment> run =>
        linkCardsFor([for (final c in run) c.card], client),
      _ => const SizedBox.shrink(),
    };

/// Message content with attachments in the session treatment: media sits on
/// the canvas above the text, while only the text portion is wrapped in the
/// chat bubble supplied by the host thread.
class ChatMessageWithAttachments extends StatelessWidget {
  const ChatMessageWithAttachments({
    super.key,
    required this.client,
    required this.body,
    required this.mine,
    this.draft = false,
    this.markdown,
    this.wrapText,
    this.softLineBreak = false,
    this.forwarded,
    this.attachments,
    this.meta,
    this.eventId,
    this.quote,
  });

  final DaemonClient client;
  final String body;
  final bool mine;
  final bool draft;
  final String Function(String text)? markdown;

  /// The event's `attachments` field; null or empty reads [body] markers.
  final Object? attachments;

  /// The message's items, and the id they are read back with.
  final Object? meta;
  final String? eventId;

  /// Structured forward origin; see [ChatMessageBody.forwarded].
  final ForwardedQuote? forwarded;

  /// Reply context. Phone chat passes a [ReplyContextLine], which sits as one
  /// quiet line above the bubble, on the bubble's side.
  final Widget? quote;

  /// Wraps only the text part, typically in the host screen's chat bubble.
  final Widget Function(Widget child)? wrapText;

  final bool softLineBreak;

  @override
  Widget build(BuildContext context) {
    Widget textPart() {
      final messageBody = ChatMessageBody(
        client: client,
        body: body,
        mine: mine,
        markdown: markdown,
        draft: draft,
        showAttachments: false,
        softLineBreak: softLineBreak,
        forwarded: forwarded,
        meta: meta,
        eventId: eventId,
      );
      return messageBody;
    }

    Widget wrappedText() {
      final child = textPart();
      return wrapText?.call(child) ?? child;
    }

    Widget withQuote(Widget message) {
      final q = quote;
      if (q == null) return message;
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment:
            mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          // The quote sits right on its bubble: its spine meets the top edge.
          Padding(
            padding:
                EdgeInsets.only(left: mine ? 0 : 10, right: mine ? 10 : 0),
            child: q,
          ),
          message,
        ],
      );
    }

    // Text and cards take turns: each run of text is its own bubble and a
    // card stands between them, so a long reply reads as a few messages.
    Widget splitText(List<ChatBodyPiece> pieces) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment:
              mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
          children: [
            for (var i = 0; i < pieces.length; i++)
              switch (pieces[i]) {
                ChatTextPiece(:final text) => wrapText!(ChatPieceText(
                    text: text,
                    child: ChatMessageBody(
                      client: client,
                      body: text,
                      mine: mine,
                      markdown: markdown,
                      draft: draft,
                      showAttachments: false,
                      softLineBreak: softLineBreak,
                      meta: meta,
                      eventId: eventId,
                    ))),
                final ChatCardPiece card => Padding(
                    padding: EdgeInsets.only(top: i == 0 ? 2 : 4, bottom: 4),
                    child: chatCardFor(card, client),
                  ),
              },
          ],
        );

    final pieces =
        wrapText != null && forwarded == null ? chatBodyPieces(body) : null;
    Widget textOrPieces() => pieces == null ? wrappedText() : splitText(pieces);

    final hasMedia =
        SentAttachmentMedia.hasAttachments(body, field: attachments);
    final items = MessageItems(
        client: client, meta: meta, ownerId: eventId);
    final hasTiles =
        MessageItemTiles.of(items, filesShown: hasMedia).isNotEmpty;
    if (!hasMedia && !hasTiles) return withQuote(textOrPieces());
    final gap = SizedBox(height: kMobile ? S.s6 : 4);
    final hasText = chatMessageHasTextContent(body) || forwarded != null;
    return withQuote(Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: kMobile && mine
          ? CrossAxisAlignment.end
          : CrossAxisAlignment.start,
      children: [
        if (hasMedia)
          SentAttachmentMedia(
            client: client,
            text: body,
            attachments: attachments,
            crossAxisAlignment: kMobile && mine
                ? CrossAxisAlignment.end
                : CrossAxisAlignment.start,
          ),
        if (hasMedia && hasText) gap,
        if (hasText) textOrPieces(),
        if (hasTiles) ...[
          // A picture or file after the words keeps a little more room than
          // a paragraph, so it never sits on the last line.
          if (hasMedia || hasText) const SizedBox(height: kCentredGap),
          MessageItemTiles(items: items, filesShown: hasMedia),
        ],
      ],
    ));
  }
}

/// What says how wide a phone bubble draws, for the round icons beside it:
/// its words, or null when files or item tiles set its width instead.
String? bubbleWidthText(String body, {Object? attachments, Object? meta}) =>
    hasAttachedItem(meta) ||
            SentAttachmentMedia.hasAttachments(body, field: attachments)
        ? null
        : body;
