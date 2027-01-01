import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:markdown/markdown.dart' as md;

import '../api.dart' show DaemonClient;
import '../app_popover.dart' show DeskGlass;
import '../components.dart' show Spinner;
import '../canvas/artifact_link_card.dart' show linkCardFor;
import '../canvas/canvas_link.dart';
import '../composer/attachment_hover_preview.dart' show attachmentMetaLine;
import '../dialog_widgets.dart' show showAppSheet;
import '../keyboard_moves.dart' show KeyFocusMark;
import '../desk/reader/preview_media.dart' show isPdfName;
import '../media_views.dart'
    show FileChip, MediaKind, VoiceNote, mediaKindOf, openMedia;
import '../platform.dart';
import '../screens/artifact_viewer.dart' show CsvTable;
import '../theme.dart';
import '../widgets.dart';
import 'brief_disclosure.dart' show CardMarkdownBody;
import 'chat_style.dart' show kUserBubbleShare;
import 'desktop_rich_cards.dart' show DesktopRichButton;
import 'message_items.dart';
import 'pdf_files.dart';
import 'quiet_tile.dart';

/// The items one message carries, and where to read them.
class MessageItems {
  MessageItems({
    required this.client,
    required Object? meta,
    this.ownerId,
  }) : list = storedMessageItems(meta);

  final DaemonClient client;
  final List<MessageItem> list;
  final String? ownerId;

  MessageItem? operator [](String id) {
    for (final item in list) {
      if (item.id == id) return item;
    }
    return null;
  }

  Future<MessageItemContent> read(MessageItem item) async {
    // A note still in the composer is not on the service yet.
    if (item.md case final md?) {
      return MessageItemContent(utf8.encode(md), 'text/markdown');
    }
    final id = ownerId ?? '';
    // Only the service's own id opens anything.
    if (id.isEmpty || id.startsWith('local-')) throw const MessageItemPending();
    return client.readMessageItem(id, item.id, bytes: _drawnHere(item));
  }

  /// Files the reader draws itself; any other opens in the app's viewer.
  static bool _drawnHere(MessageItem item) =>
      !item.isFile ||
      switch (mediaKindOf(item.title ?? '')) {
        MediaKind.image || MediaKind.text => true,
        _ => false,
      };
}

bool _isNote(MessageItem item) => item.isNote;
bool _isUpload(MessageItem item) => item.isFile;

/// The id a composer gives, which the service also uses as a missing title.
final _numbered = RegExp(r'^item\d+$');

String messageItemTitle(MessageItem item) {
  final title = item.title?.trim() ?? '';
  if (title.isNotEmpty && !(title == item.id && _numbered.hasMatch(title))) {
    return title;
  }
  if (_isNote(item)) return 'Note';
  if (_isUpload(item)) return 'File';
  return item.ref?.startsWith('canvas:') ?? false ? 'Canvas' : 'Artifact';
}

String messageItemKind(MessageItem item) {
  if (_isNote(item)) return 'Note';
  if (_isUpload(item)) {
    return attachmentMetaLine(name: item.title ?? '', sizeBytes: item.size);
  }
  return item.ref?.startsWith('canvas:') ?? false ? 'Canvas' : 'Artifact';
}

/// The card a canvas or artifact has anywhere else in a chat.
Widget? _card(MessageItem item, MessageItems items) {
  final href = item.ref ?? '', title = item.title ?? '';
  final canvas = parseCanvasRef(href);
  final artifact = parseArtifactRef(href);
  if (canvas == null && artifact == null) return null;
  return linkCardFor(
      canvas != null
          ? CanvasCardSegment(title: title, rawHref: href, ref: canvas)
          : ArtifactCardSegment(title: title, rawHref: href, ref: artifact!),
      items.client);
}

String messageItemIcon(MessageItem item) {
  if (_isNote(item)) return 'list';
  if (_isUpload(item)) return 'file';
  return item.ref?.startsWith('canvas:') ?? false ? 'board' : 'artifacts';
}

/// Lets the words inside open the message's items.
class ItemScope extends StatefulWidget {
  const ItemScope({super.key, required this.items, required this.child});
  final MessageItems items;
  final Widget child;

  @override
  State<ItemScope> createState() => _ItemScopeState();
}

class _ItemScopeState extends State<ItemScope> {
  final _links = <_ItemLinkState>{};

  // A 48-high area around the words on a phone; nearby lines split it.
  _ItemLinkState? _near(Offset point) {
    _ItemLinkState? best;
    var nearest = double.infinity;
    for (final link in _links) {
      final box = link.context.findRenderObject();
      if (box is! RenderBox || !box.attached) continue;
      final rect = box.localToGlobal(Offset.zero) & box.size;
      if (point.dx < rect.left - 8 || point.dx > rect.right + 8) continue;
      final away = (point.dy - rect.center.dy).abs();
      if (away <= math.max(24, rect.height / 2) && away < nearest) {
        best = link;
        nearest = away;
      }
    }
    return best;
  }

  @override
  Widget build(BuildContext context) {
    final child = _Items(state: this, items: widget.items, child: widget.child);
    if (!kMobile) return child;
    return _Reach(
        near: (point) => _near(point) != null,
        child: RawGestureDetector(
          behavior: HitTestBehavior.translucent,
          excludeFromSemantics: true,
          gestures: {
            _NearTap: GestureRecognizerFactoryWithHandlers<_NearTap>(
              () => _NearTap((point) => _near(point) != null),
              (tap) => tap.onTapUp =
                  (details) => _near(details.globalPosition)?.open(),
            ),
          },
          child: child,
        ));
  }
}

/// Lets a one-line message take the taps just outside it that are meant for
/// its words.
class _Reach extends SingleChildRenderObjectWidget {
  const _Reach({required this.near, required super.child});
  final bool Function(Offset point) near;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderReach(near);

  @override
  void updateRenderObject(BuildContext context, _RenderReach box) =>
      box.near = near;
}

class _RenderReach extends RenderProxyBox {
  _RenderReach(this.near);
  bool Function(Offset point) near;

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    if (size.contains(position) || !near(localToGlobal(position))) {
      return super.hitTest(result, position: position);
    }
    return super.hitTest(result,
        position: Offset(position.dx.clamp(0, size.width - 1),
            position.dy.clamp(0, size.height - 1)));
  }
}

/// Takes only taps near words that open something, so a card's own tap and a
/// bubble's long press keep working everywhere else.
class _NearTap extends TapGestureRecognizer {
  _NearTap(this.near);
  final bool Function(Offset point) near;

  @override
  bool isPointerAllowed(PointerDownEvent event) =>
      near(event.position) && super.isPointerAllowed(event);
}

class _Items extends InheritedWidget {
  const _Items(
      {required this.state, required this.items, required super.child});
  final _ItemScopeState state;
  final MessageItems items;

  static _Items? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_Items>();

  @override
  bool updateShouldNotify(_Items old) => true;
}

class ItemLinkBuilder extends MarkdownElementBuilder {
  @override
  Widget? visitElementAfterWithContext(BuildContext context, md.Element element,
          TextStyle? preferredStyle, TextStyle? parentStyle) =>
      // A Text keeps the words inside the paragraph's single RichText.
      Text.rich(TextSpan(children: [
        WidgetSpan(
          alignment: PlaceholderAlignment.baseline,
          baseline: TextBaseline.alphabetic,
          child: _ItemLink(
            id: element.attributes['id'] ?? '',
            words: element.textContent,
            style: parentStyle,
          ),
        ),
      ]));
}

/// Words with a dotted line under them. They stay plain when the message has
/// no such item.
class _ItemLink extends StatefulWidget {
  const _ItemLink({required this.id, required this.words, this.style});
  final String id;
  final String words;
  final TextStyle? style;

  @override
  State<_ItemLink> createState() => _ItemLinkState();
}

class _ItemLinkState extends State<_ItemLink> with KeyFocusMark {
  final _portal = OverlayPortalController();
  final _focus = FocusNode(debugLabel: 'item words');
  final _panel = FocusScopeNode(debugLabel: 'item');
  final _group = Object();
  Timer? _timer;
  ScrollPosition? _scroll;
  _ItemScopeState? _scope;
  bool _open = false;

  /// Opened on purpose, so it stays when the pointer leaves.
  bool _kept = false;
  Rect _words = Rect.zero;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scope = _Items.of(context)?.state;
    if (scope != _scope) {
      _scope?._links.remove(this);
      _scope = scope?.._links.add(this);
    }
    final scroll = Scrollable.maybeOf(context)?.position;
    if (scroll != _scroll) {
      _scroll?.removeListener(_close);
      _scroll = scroll?..addListener(_close);
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _scope?._links.remove(this);
    _scroll?.removeListener(_close);
    FocusManager.instance.removeEarlyKeyEventHandler(_onKey);
    _focus.dispose();
    _panel.dispose();
    super.dispose();
  }

  // Esc closes the panel from anywhere, before a composer or session sees it.
  KeyEventResult _onKey(KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.escape) {
      return KeyEventResult.ignored;
    }
    final back = _kept;
    _close();
    if (back) _focus.requestFocus();
    return KeyEventResult.handled;
  }

  void open() {
    final data = _Items.of(context)?.items;
    final item = data?[widget.id];
    if (data == null || item == null) return;
    if (_NoteLinks.of(context) case final note?) {
      note.onOpen(item);
      return;
    }
    if (kMobile) {
      unawaited(openMessageItem(context, data, item));
      return;
    }
    _show(keep: true);
  }

  void _show({required bool keep}) {
    _timer?.cancel();
    if (!mounted) return;
    if (!_open) {
      final box = context.findRenderObject() as RenderBox;
      final overlay = Overlay.of(context, rootOverlay: true)
          .context
          .findRenderObject() as RenderBox;
      _words = box.localToGlobal(Offset.zero, ancestor: overlay) & box.size;
      FocusManager.instance.addEarlyKeyEventHandler(_onKey);
      _portal.show();
    }
    setState(() {
      _open = true;
      _kept = _kept || keep;
    });
    if (keep) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _open) _panel.requestFocus();
      });
    }
  }

  void _close() {
    _timer?.cancel();
    if (!_open || !mounted) return;
    FocusManager.instance.removeEarlyKeyEventHandler(_onKey);
    _portal.hide();
    setState(() => _open = _kept = false);
  }

  void _enter() {
    _timer?.cancel();
    if (!_open && _NoteLinks.of(context) == null) {
      _timer =
          Timer(const Duration(milliseconds: 250), () => _show(keep: false));
    }
  }

  // Long enough to cross from the words to the panel.
  void _leave() {
    _timer?.cancel();
    if (!_kept) _timer = Timer(const Duration(milliseconds: 200), _close);
  }

  @override
  Widget build(BuildContext context) {
    final data = _Items.of(context)?.items;
    final item = data?[widget.id];
    final style = widget.style ?? DefaultTextStyle.of(context).style;
    // The paragraph around the words already scales them.
    final text =
        Text(widget.words, style: style, textScaler: TextScaler.noScaling);
    if (data == null || item == null) return text;
    final ink = style.color ?? AppColors.fg1;
    final marked = _open || keyFocus;
    final words = DecoratedBox(
      decoration: BoxDecoration(
        color: marked ? ink.withValues(alpha: 0.14) : null,
        borderRadius: BorderRadius.circular(3),
      ),
      position: DecorationPosition.background,
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(3),
          border: keyFocus
              ? Border.all(
                  color: AppColors.accent,
                  width: 2,
                  strokeAlign: BorderSide.strokeAlignOutside)
              : null,
        ),
        child: CustomPaint(
          foregroundPainter: _DottedLine(ink.withValues(alpha: 0.8)),
          child: text,
        ),
      ),
    );
    final target = Semantics(
      button: true,
      expanded: kMobile ? null : _open,
      label: '${widget.words}, opens ${messageItemKind(item).toLowerCase()}',
      onTap: open,
      excludeSemantics: true,
      child: FocusableActionDetector(
        focusNode: _focus,
        mouseCursor: SystemMouseCursors.click,
        onFocusChange: focusChanged,
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) {
            open();
            return null;
          }),
        },
        child: kMobile
            ? words
            : MouseRegion(
                onEnter: (_) => _enter(),
                onExit: (_) => _leave(),
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: open,
                  child: words,
                ),
              ),
      ),
    );
    if (kMobile) return target;
    return TapRegion(
      groupId: _group,
      child: OverlayPortal.targetsRootOverlay(
        controller: _portal,
        overlayChildBuilder: (_) => CustomSingleChildLayout(
          delegate: _BesideWords(_words),
          child: TapRegion(
            groupId: _group,
            onTapOutside: (_) => _close(),
            child: MouseRegion(
              onEnter: (_) => _timer?.cancel(),
              onExit: (_) => _leave(),
              child: SelectionContainer.disabled(
                child: FocusScope(
                  node: _panel,
                  child: _ItemPanel(items: data, item: item, close: _close),
                ),
              ),
            ),
          ),
        ),
        child: target,
      ),
    );
  }
}

class _DottedLine extends CustomPainter {
  const _DottedLine(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final dot = Paint()..color = color;
    for (var x = 0.75; x < size.width; x += 3) {
      canvas.drawCircle(Offset(x, size.height - 1), 0.75, dot);
    }
  }

  @override
  bool shouldRepaint(_DottedLine old) => old.color != color;
}

/// Above the words when it fits there, below them otherwise.
class _BesideWords extends SingleChildLayoutDelegate {
  const _BesideWords(this.words);
  final Rect words;
  static const _gap = 6.0, _edge = 8.0;

  double _above() => words.top - _gap - _edge;
  double _below(double height) => height - words.bottom - _gap - _edge;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final size = constraints.biggest;
    final room = math.max(_above(), _below(size.height));
    return BoxConstraints(
      maxWidth: math.min(360, size.width - 2 * _edge),
      maxHeight: math.max(120, math.min(420, room)),
    );
  }

  @override
  Offset getPositionForChild(Size size, Size child) {
    final above = _above() >= child.height || _above() >= _below(size.height);
    return Offset(
      words.left
          .clamp(_edge, math.max(_edge, size.width - child.width - _edge)),
      above
          ? math.max(_edge, words.top - _gap - child.height)
          : words.bottom + _gap,
    );
  }

  @override
  bool shouldRelayout(_BesideWords old) => old.words != words;
}

/// The desktop panel. A link inside a note opens in the same panel.
class _ItemPanel extends StatefulWidget {
  const _ItemPanel(
      {required this.items, required this.item, required this.close});
  final MessageItems items;
  final MessageItem item;
  final VoidCallback close;

  @override
  State<_ItemPanel> createState() => _ItemPanelState();
}

class _ItemPanelState extends State<_ItemPanel> {
  late final _stack = [widget.item];

  @override
  Widget build(BuildContext context) {
    final item = _stack.last;
    return SizedBox(
      width: 360,
      child: DeskGlass(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 6, 6, 0),
              child: Row(children: [
                if (_stack.length > 1)
                  IconBtn('chevron-left',
                      tooltip: 'Back',
                      size: 28,
                      iconSize: 14,
                      onTap: () => setState(_stack.removeLast)),
                Expanded(
                  child: Text.rich(
                    TextSpan(children: [
                      TextSpan(
                          text: messageItemTitle(item),
                          style: sans(13,
                              weight: FontWeight.w500, color: AppColors.fg1)),
                      TextSpan(
                          text: messageItemKind(item) == messageItemTitle(item)
                              ? ''
                              : '  ${messageItemKind(item)}',
                          style: sans(12, color: AppColors.fg3)),
                    ]),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                IconBtn('x',
                    tooltip: 'Close',
                    size: 28,
                    iconSize: 14,
                    onTap: widget.close),
              ]),
            ),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(12, 6, 12, 12),
                child: _ItemContent(
                  key: ValueKey(_stack.length),
                  items: widget.items,
                  item: item,
                  onOpen: (next) => setState(() => _stack.add(next)),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Opens [item] over the page: a sheet on a phone. Back returns to the words.
Future<void> openMessageItem(
    BuildContext context, MessageItems items, MessageItem item) async {
  // On a phone, a file the reader can't draw opens straight in the file
  // viewer, where it can be downloaded, with no sheet holding only its chip
  // first. A voice note still plays in the sheet.
  if (kMobile &&
      item.isFile &&
      !MessageItems._drawnHere(item) &&
      mediaKindOf(item.title ?? '') != MediaKind.audio) {
    try {
      final content = await items.read(item);
      final path = content.path;
      if (path != null &&
          !content.type.startsWith('audio/') &&
          context.mounted) {
        openMedia(context, items.client, path, name: messageItemTitle(item));
        return;
      }
    } catch (_) {
      // The sheet says why it can't be opened.
    }
  }
  if (!context.mounted) return;
  return _openItemSheet(context, items, item);
}

Future<void> _openItemSheet(
        BuildContext context, MessageItems items, MessageItem item) =>
    showAppSheet<void>(
      context,
      title: messageItemTitle(item),
      subtitle: messageItemKind(item) == messageItemTitle(item)
          ? null
          : messageItemKind(item),
      child: _ItemContent(
        items: items,
        item: item,
        onOpen: (next) => openMessageItem(context, items, next),
      ),
    );

class _ItemContent extends StatefulWidget {
  const _ItemContent(
      {super.key,
      required this.items,
      required this.item,
      required this.onOpen});
  final MessageItems items;
  final MessageItem item;
  final void Function(MessageItem next) onOpen;

  @override
  State<_ItemContent> createState() => _ItemContentState();
}

class _ItemContentState extends State<_ItemContent> {
  Future<MessageItemContent>? _content;

  bool get _fetched => widget.item.md == null && !_shared;
  bool get _shared => !_isNote(widget.item) && !_isUpload(widget.item);

  @override
  void initState() {
    super.initState();
    if (_fetched) _content = widget.items.read(widget.item);
  }

  Widget _words(String text) => Text(text,
      style: sans(kMobile ? 15 : 13, height: 1.45, color: AppColors.fg2));

  Widget _markdown(String text) => _NoteLinks(
        items: widget.items,
        onOpen: widget.onOpen,
        child: CardMarkdownBody(
          body: text,
          selectable: false,
          blockSpacing: 8,
          style: sans(kMobile ? 15 : 13, height: 1.45, color: AppColors.fg2),
        ),
      );

  Widget _file(MessageItemContent content) {
    final name = widget.item.title ?? '';
    final type = content.type;
    if (type.startsWith('image/') || mediaKindOf(name) == MediaKind.image) {
      return Image.memory(Uint8List.fromList(content.bytes),
          semanticLabel: name,
          errorBuilder: (_, __, ___) =>
              _words('This picture cannot be shown here.'));
    }
    if (name.toLowerCase().endsWith('.csv') || type == 'text/csv') {
      return CsvTable(text: content.text);
    }
    if (type == 'text/markdown') return _markdown(content.text);
    if (type.startsWith('text/') || mediaKindOf(name) == MediaKind.text) {
      return Text(content.text, style: mono(12.5, color: AppColors.fg1));
    }
    final path = content.path;
    if (path == null) return _words('This kind of file cannot be shown here.');
    if (type.startsWith('audio/') || mediaKindOf(name) == MediaKind.audio) {
      return VoiceNote(client: widget.items.client, path: path);
    }
    return Align(
      alignment: Alignment.centerLeft,
      child: FileChip(
          client: widget.items.client,
          path: path,
          name: name,
          sizeBytes: widget.item.size),
    );
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    if (item.md case final note?) return _markdown(note);
    if (_card(item, widget.items) case final card?) return card;
    return FutureBuilder(
      future: _content,
      builder: (context, read) {
        if (read.connectionState != ConnectionState.done) {
          return const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: Align(alignment: Alignment.centerLeft, child: Spinner()),
          );
        }
        if (read.error is MessageItemPending) {
          return _words('This opens once the message is sent.');
        }
        if (read.error is MessageItemGone) {
          return _words('This is no longer available.');
        }
        if (read.hasError) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _words('This could not load.'),
              const SizedBox(height: 12),
              DesktopRichButton('Retry',
                  onTap: () => setState(() {
                        _content = widget.items.read(widget.item);
                      })),
            ],
          );
        }
        final content = read.requireData;
        return _isNote(item) ? _markdown(content.text) : _file(content);
      },
    );
  }
}

/// Links inside a note go to the panel already open, not to a second one.
class _NoteLinks extends StatelessWidget {
  const _NoteLinks(
      {required this.items, required this.onOpen, required this.child});
  final MessageItems items;
  final void Function(MessageItem next) onOpen;
  final Widget child;

  static _NoteLinks? of(BuildContext context) =>
      context.findAncestorWidgetOfExactType<_NoteLinks>();

  @override
  Widget build(BuildContext context) => ItemScope(items: items, child: child);
}

/// The tiles of a message: one for each attached item its files do not
/// already show.
class MessageItemTiles extends StatelessWidget {
  const MessageItemTiles(
      {super.key,
      required this.items,
      required this.filesShown,
      this.end = false});
  final MessageItems items;

  /// On the right, no wider than a bubble.
  final bool end;

  /// The message's own attachments already draw its files.
  final bool filesShown;

  static List<MessageItem> of(MessageItems items, {required bool filesShown}) =>
      [
        for (final item in items.list)
          if (item.attach && !(filesShown && _isUpload(item))) item,
      ];

  @override
  Widget build(BuildContext context) => end
      ? LayoutBuilder(
          builder: (_, box) => Align(
              alignment: Alignment.centerRight,
              child: ConstrainedBox(
                  constraints:
                      BoxConstraints(maxWidth: box.maxWidth * kUserBubbleShare),
                  child: _column(context))))
      : _column(context);

  Widget _column(BuildContext context) {
    final shown = of(items, filesShown: filesShown);
    // Sent PDFs show their first page, together where the first one is.
    final pdfs = [
      for (final item in shown)
        if (_isPdfUpload(item)) item
    ];
    final byKey = {for (final item in pdfs) _pdfKey(items, item): item};
    final parts = <Widget>[];
    for (final item in shown) {
      final Widget part;
      if (_isPdfUpload(item)) {
        if (item != pdfs.first) continue;
        part = MessagePdfStack(
            client: items.client,
            end: end,
            items: [
              for (final e in byKey.entries)
                (path: e.key, caption: messageItemTitle(e.value))
            ],
            pdfAt: (s) => _pdfAddress(items, byKey[s.path]!),
            onOpen: (s) =>
                unawaited(openMessageItem(context, items, byKey[s.path]!)));
      } else if (_card(item, items) case final card?) {
        part = card;
      } else {
        part = QuietTile(
            icon: messageItemIcon(item),
            name: messageItemTitle(item),
            detail: messageItemKind(item),
            onTap: () => unawaited(openMessageItem(context, items, item)));
      }
      if (parts.isNotEmpty) parts.add(const SizedBox(height: 6));
      parts.add(part);
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment:
          end ? CrossAxisAlignment.end : CrossAxisAlignment.start,
      children: parts,
    );
  }
}

bool _isPdfUpload(MessageItem item) =>
    _isUpload(item) && isPdfName(item.title ?? '');

/// A sent PDF's place in its stack: its message, its id, and its name last,
/// so the stack knows it by its kind.
String _pdfKey(MessageItems items, MessageItem item) =>
    'item:${items.ownerId ?? ''}/${item.id}/${messageItemTitle(item)}';

/// Where each sent PDF is kept, asked once for the session.
final _pdfAddresses = <String, Future<Uri?>>{};

Future<Uri?> _pdfAddress(MessageItems items, MessageItem item) {
  final owner = items.ownerId ?? '';
  // Not on the service yet: its tile shows its icon until it is.
  if (owner.isEmpty || owner.startsWith('local-')) return Future.value(null);
  final key = '$owner/${item.id}';
  return _pdfAddresses.putIfAbsent(key, () async {
    try {
      final found =
          await items.client.readMessageItem(owner, item.id, bytes: false);
      final path = found.path;
      if (path == null || path.isEmpty) return null;
      return Uri.parse(items.client.fileUrl(path));
    } catch (_) {
      _pdfAddresses.remove(key);
      return null;
    }
  });
}

/// Text whose words open its items, with the attached ones under it.
class WithItems extends StatelessWidget {
  const WithItems(
      {super.key,
      required this.items,
      this.child,
      this.filesShown = false,
      this.end = false});
  final MessageItems items;
  final bool filesShown;

  /// Tiles sit on the right, under the user's own bubble.
  final bool end;

  /// Null when the message is only its attached items.
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final child = this.child ?? const SizedBox.shrink();
    if (items.list.isEmpty) return child;
    final words = ItemScope(items: items, child: child);
    if (MessageItemTiles.of(items, filesShown: filesShown).isEmpty) {
      return words;
    }
    return Column(
      crossAxisAlignment:
          end ? CrossAxisAlignment.end : CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (this.child != null) ...[words, const SizedBox(height: 8)],
        MessageItemTiles(items: items, filesShown: filesShown, end: end),
      ],
    );
  }
}

/// What a message carries but does not show as a tile, for Message info.
class MessageItemList extends StatelessWidget {
  const MessageItemList({super.key, required this.items});
  final MessageItems items;

  static bool any(MessageItems items) => items.list.any((i) => !i.attach);

  @override
  Widget build(BuildContext context) {
    if (!any(items)) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 12, bottom: 4),
          child: Text('Sent with this message',
              style: sans(kMobile ? 13 : 12, color: AppColors.fg2)),
        ),
        for (final item in items.list)
          if (!item.attach) _ItemRow(items: items, item: item),
      ],
    );
  }
}

/// One line of the list in Message info.
class _ItemRow extends StatelessWidget {
  const _ItemRow(
      {required this.items, required this.item});
  final MessageItems items;
  final MessageItem item;

  @override
  Widget build(BuildContext context) => Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(kMobile ? 16 : 10),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => unawaited(openMessageItem(context, items, item)),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 56),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
              child: Row(children: [
                AppIcon(messageItemIcon(item), size: 18, color: AppColors.fg2),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(messageItemTitle(item),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: sans(kMobile ? 15 : 13, color: AppColors.fg1)),
                      Text(messageItemKind(item),
                          style: sans(12, color: AppColors.fg2)),
                    ],
                  ),
                ),
                AppIcon('chevron-right', size: 16, color: AppColors.fg3),
              ]),
            ),
          ),
        ),
      );
}
