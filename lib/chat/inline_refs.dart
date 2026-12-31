import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:markdown/markdown.dart' as md;

import '../api.dart';
import '../canvas/canvas_link.dart';
import '../media_views.dart' show DaemonScope;
import '../platform.dart';
import '../theme.dart';
import '../toast.dart';
import '../widgets.dart' show AppIcon, openMarkdownLink;
import 'item_reader.dart' show ItemLinkBuilder;
import 'message_items.dart' show MessageItemSyntax, messageItemTag;

/// What an inline reference points at.
enum InlineRefKind { canvas, artifact, task, session, agent, thread }

/// A parsed in-app reference such as `task:<id>` or `canvas:<id>/<frame>@3`.
class InlineRef {
  const InlineRef(this.kind, this.id, this.href);

  final InlineRefKind kind;

  /// The target id with the scheme removed (a revision stays on [href]).
  final String id;

  /// The original href, used to open the target so rev pins survive.
  final String href;

  String get noun => switch (kind) {
        InlineRefKind.canvas => 'canvas',
        InlineRefKind.artifact => 'artifact',
        InlineRefKind.task => 'task',
        InlineRefKind.session => 'session',
        InlineRefKind.agent => 'agent',
        InlineRefKind.thread => id.startsWith('group:') ? 'group' : 'chat',
      };

  String get icon => switch (kind) {
        InlineRefKind.canvas => 'grid',
        InlineRefKind.artifact => 'file-text',
        InlineRefKind.task => 'check-square',
        InlineRefKind.session => 'terminal',
        InlineRefKind.agent => 'bot',
        InlineRefKind.thread => 'message-circle',
      };

  /// A short label for a bare reference before or without metadata.
  String get fallbackLabel {
    String short(String s) => s.length > 8 ? s.substring(0, 8) : s;
    return switch (kind) {
      InlineRefKind.canvas =>
        parseCanvasRef(href)?.frameId ?? id.split('@').first,
      InlineRefKind.artifact => id.split('/').last,
      InlineRefKind.task => 'Task ${short(id)}',
      InlineRefKind.session => 'Session ${short(id)}',
      InlineRefKind.agent => id,
      InlineRefKind.thread => id.startsWith('group:')
          ? 'Group chat'
          : id.startsWith('task:')
              ? 'Task room'
              : 'Chat',
    };
  }

  String get cacheKey => '${kind.name}:$id';

  @override
  bool operator ==(Object other) =>
      other is InlineRef && other.kind == kind && other.href == href;

  @override
  int get hashCode => Object.hash(kind, href);
}

final _ws = RegExp(r'\s');
final _taskOrSessionId = RegExp(r'^[A-Za-z0-9][A-Za-z0-9_-]{5,}$');
final _hasDigit = RegExp(r'\d');
final _agentId = RegExp(r'^[A-Za-z][A-Za-z0-9_-]{1,63}$');
final _threadId = RegExp(r'^[A-Za-z0-9][A-Za-z0-9:_|.@-]*[A-Za-z0-9]$');

/// Parses an in-app reference href. With [bare], only ids that cannot be
/// mistaken for prose are accepted (`task:` and `session:` need a digit).
InlineRef? parseInlineRef(String? href, {bool bare = false}) {
  final h = (href ?? '').trim();
  final cut = h.indexOf(':');
  if (cut <= 0 || _ws.hasMatch(h)) return null;
  final scheme = h.substring(0, cut);
  var id = h.substring(cut + 1);
  try {
    id = Uri.decodeComponent(id);
  } catch (_) {}
  if (id.isEmpty) return null;
  switch (scheme) {
    case 'canvas':
      final ref = parseCanvasRef(h);
      if (ref == null) return null;
      return InlineRef(InlineRefKind.canvas, ref.canvasId, h);
    case 'artifact':
      final ref = parseArtifactRef(h);
      if (ref == null) return null;
      return InlineRef(InlineRefKind.artifact, ref.id, h);
    case 'task':
      if (id.startsWith('task:')) id = id.substring(5);
      if (bare && (!_taskOrSessionId.hasMatch(id) || !_hasDigit.hasMatch(id))) {
        return null;
      }
      return InlineRef(InlineRefKind.task, id, h);
    case 'session':
      if (bare && (!_taskOrSessionId.hasMatch(id) || !_hasDigit.hasMatch(id))) {
        return null;
      }
      return InlineRef(InlineRefKind.session, id, h);
    case 'agent':
      if (bare && !_agentId.hasMatch(id)) return null;
      return InlineRef(InlineRefKind.agent, id, h);
    case 'thread':
      if (bare && !_threadId.hasMatch(id)) return null;
      return InlineRef(InlineRefKind.thread, id, h);
  }
  return null;
}

const _schemes = 'canvas|artifact|task|session|agent|thread';
const refTag = 'snippet-ref';

md.Element _refElement(InlineRef ref, String label) =>
    md.Element(refTag, [md.Text(label.isEmpty ? ref.fallbackLabel : label)])
      ..attributes['href'] = ref.href
      ..attributes['label'] = label;

String _plainTitle(String raw) => raw
    .trim()
    .replaceAll(r'\[', '[')
    .replaceAll(r'\]', ']')
    .replaceAll(RegExp(r'[*_`]'), '');

/// `[title](task:<id>)` and the other in-app schemes, as an inline chip.
class MarkdownRefSyntax extends md.InlineSyntax {
  MarkdownRefSyntax()
      : super(r'\[((?:\\.|[^\]\n])+)\]\(((?:' + _schemes + r'):[^)\s]+)\)',
            startCharacter: 0x5B);

  @override
  bool tryMatch(md.InlineParser parser, [int? startMatchPos]) {
    final pos = startMatchPos ?? parser.pos;
    if (parser.source.codeUnitAt(pos) != 0x5B) return false;
    final m = pattern.matchAsPrefix(parser.source, pos);
    if (m == null) return false;
    final ref = parseInlineRef(m.group(2));
    if (ref == null) return false;
    parser.writeText();
    parser.addNode(_refElement(ref, _plainTitle(m.group(1)!)));
    parser.consume(m[0]!.length);
    return true;
  }

  @override
  bool onMatch(md.InlineParser parser, Match match) => false;
}

/// A bare `task:<id>` style reference in prose, as an inline chip.
class BareRefSyntax extends md.InlineSyntax {
  BareRefSyntax()
      : super(r'(?<![\w/:@.\-\\])(?:canvas|artifact|task|session|agent|thread)'
            r':[^\s<>()\[\]`*…]*[^\s<>()\[\]`*….,;:!?"'
            "']");

  @override
  bool tryMatch(md.InlineParser parser, [int? startMatchPos]) {
    final pos = startMatchPos ?? parser.pos;
    final c = parser.source.codeUnitAt(pos);
    // Only the first letter of a scheme can start a match.
    if (c != 0x63 && c != 0x61 && c != 0x74 && c != 0x73) return false;
    final m = pattern.matchAsPrefix(parser.source, pos);
    if (m == null) return false;
    final ref = parseInlineRef(m.group(0), bare: true);
    if (ref == null) return false;
    parser.writeText();
    parser.addNode(_refElement(ref, ''));
    parser.consume(m[0]!.length);
    return true;
  }

  @override
  bool onMatch(md.InlineParser parser, Match match) => false;
}

/// Element tag for an `@name` mention in prose.
const mentionTag = 'mention';

/// An `@name` mention in prose (`@snippet`, `@human`, `@everyone`). The
/// boundary keeps `mail@host`, `@scope/package` and `@x.com` plain; code
/// spans never reach it.
class MentionSyntax extends md.InlineSyntax {
  MentionSyntax()
      : super(r'(?<![\w@./\\-])@[A-Za-z][A-Za-z0-9_-]*(?![\w/]|\.\w)',
            startCharacter: 0x40);

  @override
  bool onMatch(md.InlineParser parser, Match match) {
    parser.addNode(md.Element.text(mentionTag, match[0]!));
    return true;
  }
}

/// Draws a mention as a soft pill: the accent ink, a step heavier, on a
/// faint wash of the same ink. On the monochrome palettes the accent is the
/// body ink, so the wash is what sets the name apart.
class MentionBuilder extends MarkdownElementBuilder {
  @override
  Widget? visitElementAfterWithContext(BuildContext context, md.Element element,
      TextStyle? preferredStyle, TextStyle? parentStyle) {
    return Text.rich(TextSpan(children: [
      WidgetSpan(
        alignment: PlaceholderAlignment.baseline,
        baseline: TextBaseline.alphabetic,
        child: MentionPill(element.textContent, style: parentStyle),
      ),
    ]));
  }
}

/// One `@name` in prose.
class MentionPill extends StatelessWidget {
  const MentionPill(this.name, {super.key, this.style});
  final String name;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final ink = AppColors.accent;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      decoration: BoxDecoration(
        color: ink.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(5),
      ),
      child: Text(name,
          style: (style ?? const TextStyle())
              .copyWith(color: ink, fontWeight: W.strong)),
    );
  }
}

/// Syntaxes every message renderer adds so references render as chips and
/// mentions stand out.
final List<md.InlineSyntax> refInlineSyntaxes = List.unmodifiable([
  MessageItemSyntax(),
  MarkdownRefSyntax(),
  BareRefSyntax(),
  MentionSyntax(),
]);

/// Builders entry that draws [refTag] elements as [InlineRefChip]s and
/// [mentionTag] elements in the accent ink.
final Map<String, MarkdownElementBuilder> refBuilders = Map.unmodifiable({
  refTag: InlineRefBuilder(),
  mentionTag: MentionBuilder(),
  messageItemTag: ItemLinkBuilder(),
});

class InlineRefBuilder extends MarkdownElementBuilder {
  @override
  Widget? visitElementAfterWithContext(BuildContext context, md.Element element,
      TextStyle? preferredStyle, TextStyle? parentStyle) {
    final ref = parseInlineRef(element.attributes['href']);
    if (ref == null) return null;
    // A Text keeps the chip inside the paragraph's single RichText.
    return Text.rich(TextSpan(children: [
      WidgetSpan(
        alignment: PlaceholderAlignment.middle,
        child: InlineRefChip(
          ref: ref,
          label: element.attributes['label'] ?? '',
          textStyle: parentStyle,
        ),
      ),
    ]));
  }
}

/// What the client knows about a reference target.
class RefInfo {
  const RefInfo({
    this.title,
    this.missing = false,
    this.archived = false,
    this.canonical,
    this.target,
  });
  const RefInfo.missing() : this(missing: true);

  /// Maps a resolver result; null when the outcome is unknown (internal
  /// error or a result for another kind).
  static RefInfo? fromResolved(InlineRef ref, ResolvedRef r) {
    if (r.kind != null && r.kind != ref.kind.name) return null;
    if (r.ok) {
      return RefInfo(
        title: r.title,
        archived: r.archived,
        canonical: r.canonical,
        target: r.target,
      );
    }
    if (r.errorCode == 'internal') return null;
    // The resolver never resolves lane and inbox sessions, yet they still open.
    if (ref.kind == InlineRefKind.session && r.errorCode == 'not_found') {
      return null;
    }
    return const RefInfo.missing();
  }

  final String? title;

  /// Gone, invisible to this user or malformed; the daemon does not say which.
  final bool missing;

  /// Still openable, but archived (or a settled session).
  final bool archived;

  /// The daemon's normalised ref, keeping revision pins and anchors.
  final String? canonical;

  /// Kind-specific navigation metadata from the resolver.
  final Map<String, dynamic>? target;
}

/// Looks up reference titles and availability; null means unknown.
abstract class InlineRefResolver {
  Future<RefInfo?> resolve(InlineRef ref);
}

/// Overrides the resolver below it (tests, previews).
class InlineRefResolverScope extends InheritedWidget {
  const InlineRefResolverScope(
      {super.key, required this.resolver, required super.child});

  final InlineRefResolver resolver;

  static InlineRefResolver? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<InlineRefResolverScope>()
      ?.resolver;

  @override
  bool updateShouldNotify(InlineRefResolverScope oldWidget) =>
      oldWidget.resolver != resolver;
}

/// Lets chips under [child] resolve through the message's own [client] when no
/// resolver is already in scope.
Widget withRefResolver(
    BuildContext context, DaemonClient? client, Widget child) {
  if (client == null || InlineRefResolverScope.maybeOf(context) != null) {
    return child;
  }
  return InlineRefResolverScope(
      resolver: DaemonRefResolver.forClient(client), child: child);
}

bool _is404(Object e) =>
    (e is CanvasHttpException && e.statusCode == 404) ||
    e.toString().contains('(HTTP 404)');

/// Resolves references through `/references/resolve`, batching every chip
/// that asks in the same frame. Cached per [DaemonClient] (one daemon and
/// token), so nothing crosses users or machines. Daemons without the route,
/// or a failed batch, fall back to the older per-kind lookups.
class DaemonRefResolver implements InlineRefResolver {
  DaemonRefResolver._(this.client);

  final DaemonClient client;

  static final _byClient = Expando<DaemonRefResolver>('DaemonRefResolver');
  static const _ttl = Duration(minutes: 5);

  factory DaemonRefResolver.forClient(DaemonClient client) =>
      _byClient[client] ??= DaemonRefResolver._(client);

  final _cache = <String, (DateTime, Future<RefInfo?>)>{};
  final _lists = <String, (DateTime, Future<List<Object>>)>{};
  final _pending = <String, (InlineRef, Completer<RefInfo?>)>{};
  bool _flushQueued = false;
  DateTime? _unsupportedAt;

  bool _fresh(DateTime at) => DateTime.now().difference(at) < _ttl;

  Future<List<T>> _list<T extends Object>(
      String key, Future<List<T>> Function() load) async {
    final hit = _lists[key];
    if (hit != null && _fresh(hit.$1)) return (await hit.$2).cast<T>();
    final f = load();
    _lists[key] = (DateTime.now(), f);
    return f;
  }

  @override
  Future<RefInfo?> resolve(InlineRef ref) {
    // The full href, so canvas frames and revisions each get their own title.
    final key = ref.href;
    final hit = _cache[key];
    if (hit != null && _fresh(hit.$1)) return hit.$2;
    final unsupported = _unsupportedAt;
    final Future<RefInfo?> f;
    if (unsupported != null && _fresh(unsupported)) {
      f = _legacy(ref);
    } else {
      final c = Completer<RefInfo?>();
      _pending[key] = (ref, c);
      if (!_flushQueued) {
        _flushQueued = true;
        scheduleMicrotask(_flush);
      }
      f = c.future;
    }
    _cache[key] = (DateTime.now(), f);
    // Unknown outcomes are not cached, so a later chip retries.
    f.then((info) {
      if (info == null && identical(_cache[key]?.$2, f)) _cache.remove(key);
    }, onError: (_) {});
    return f;
  }

  Future<void> _flush() async {
    _flushQueued = false;
    final batch = _pending.values.toList();
    _pending.clear();
    const max = DaemonClient.maxResolveBatch;
    await Future.wait([
      for (var i = 0; i < batch.length; i += max)
        _resolveChunk(
            batch.sublist(i, i + max > batch.length ? batch.length : i + max)),
    ]);
  }

  Future<void> _resolveChunk(
      List<(InlineRef, Completer<RefInfo?>)> chunk) async {
    List<ResolvedRef> results;
    try {
      results =
          await client.resolveReferences([for (final e in chunk) e.$1.href]);
    } catch (e) {
      if (e is ReferenceResolverUnsupported) _unsupportedAt = DateTime.now();
      for (final (ref, c) in chunk) {
        c.complete(_legacy(ref));
      }
      return;
    }
    for (var i = 0; i < chunk.length; i++) {
      final (ref, c) = chunk[i];
      final info = RefInfo.fromResolved(ref, results[i]);
      c.complete(info == null && ref.kind == InlineRefKind.session
          ? _legacy(ref)
          : info);
    }
  }

  Future<RefInfo?> _legacy(InlineRef ref) => _lookup(ref)
      .catchError((Object e) => _is404(e) ? const RefInfo.missing() : null);

  Future<RefInfo?> _lookup(InlineRef ref) async {
    switch (ref.kind) {
      case InlineRefKind.canvas:
      case InlineRefKind.artifact:
        final card = await client.resolveArtifactCard('artifact:${ref.id}');
        if (card == null) return const RefInfo.missing();
        final title = '${card['title'] ?? ''}'.trim();
        return RefInfo(title: title.isEmpty ? null : title);
      case InlineRefKind.task:
        return RefInfo(title: (await client.getTask(ref.id)).title);
      case InlineRefKind.session:
        // No single-session endpoint; use what the session list has loaded.
        final s = knownSessions[ref.id];
        return s == null ? null : RefInfo(title: s.title);
      case InlineRefKind.agent:
        final agents = await _list('agents', client.coordinationAgents);
        for (final a in agents) {
          if (a.id == ref.id) return RefInfo(title: a.displayName);
        }
        return const RefInfo.missing();
      case InlineRefKind.thread:
        final id = ref.id;
        if (id.startsWith('task:')) {
          final task = await client.getTask(id.substring(5));
          return RefInfo(title: task.title);
        }
        if (id.startsWith('group:')) {
          final groups = await _list('groups', client.groupsIncludingArchived);
          final gid = id.substring(6);
          for (final g in groups) {
            if (g.id == gid || g.id == id) {
              return RefInfo(title: g.title);
            }
          }
          return const RefInfo.missing();
        }
        final threads = await _list('directs', () => client.directThreads());
        for (final t in threads) {
          if (t.threadId == id) return RefInfo(title: t.title);
        }
        return null;
    }
  }
}

/// A compact in-prose chip for an in-app reference. Resolves a title for bare
/// refs, dims itself when the target is gone, and opens the target on tap.
class InlineRefChip extends StatefulWidget {
  const InlineRefChip({
    super.key,
    required this.ref,
    this.label = '',
    this.textStyle,
    this.info,
  });

  final InlineRef ref;

  /// The author's link text; empty for a bare reference.
  final String label;
  final TextStyle? textStyle;

  /// Known state; skips the lookup (rich cards that already resolved it).
  final RefInfo? info;

  @override
  State<InlineRefChip> createState() => _InlineRefChipState();
}

class _InlineRefChipState extends State<InlineRefChip> {
  RefInfo? _info;
  Object? _for;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _resolve();
  }

  @override
  void didUpdateWidget(InlineRefChip old) {
    super.didUpdateWidget(old);
    if (old.ref != widget.ref || old.info != widget.info) _resolve();
  }

  void _resolve() {
    if (widget.info != null) {
      _info = widget.info;
      return;
    }
    final resolver = InlineRefResolverScope.maybeOf(context) ??
        switch (DaemonScope.maybeOf(context) ?? DaemonScope.current) {
          final c? => DaemonRefResolver.forClient(c),
          null => null,
        };
    final key = (resolver, widget.ref);
    if (resolver == null || key == _for) return;
    _for = key;
    resolver.resolve(widget.ref).then((info) {
      if (mounted && _for == key && info != null) setState(() => _info = info);
    }, onError: (_) {});
  }

  String get _label {
    if (widget.label.trim().isNotEmpty) return widget.label.trim();
    final t = _info?.title?.trim() ?? '';
    return t.isNotEmpty ? t : widget.ref.fallbackLabel;
  }

  String get _archivedWord =>
      widget.ref.kind == InlineRefKind.session ? 'ended' : 'archived';

  void _open() {
    if (_info?.missing ?? false) {
      toast(context, 'That ${widget.ref.noun} is no longer available.');
      return;
    }
    openMarkdownLink(widget.ref.href, context, _label);
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    final missing = _info?.missing ?? false;
    final archived = !missing && (_info?.archived ?? false);
    final state = missing ? 'unavailable' : (archived ? _archivedWord : null);
    final base = widget.textStyle ?? DefaultTextStyle.of(context).style;
    final size = (base.fontSize ?? 14) * 0.93;
    final ink = base.color ?? AppColors.fg1;
    final fg = !kMobile && (missing || archived)
        ? AppColors.fg2
        : missing
        ? ink.withValues(alpha: 0.5)
        : archived
            ? ink.withValues(alpha: 0.7)
            : ink;
    final label = _label;
    final tip = missing
        ? '${widget.ref.noun[0].toUpperCase()}${widget.ref.noun.substring(1)} unavailable: archived, deleted or no access'
        : archived
            ? 'Open ${widget.ref.noun} ($state)'
            : 'Open ${widget.ref.noun}';
    return Semantics(
      button: true,
      label: missing
          ? '$label, unavailable'
          : 'Open ${widget.ref.noun} $label${archived ? ', $state' : ''}',
      excludeSemantics: true,
      child: Tooltip(
        message: tip,
        waitDuration: const Duration(milliseconds: 500),
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _open,
            child: Container(
              constraints: const BoxConstraints(maxWidth: 280),
              margin: const EdgeInsets.symmetric(horizontal: 1),
              padding: const EdgeInsets.fromLTRB(5, 1, 6, 1),
              decoration: BoxDecoration(
                color: ink.withValues(alpha: missing ? 0.05 : 0.09),
                borderRadius: BorderRadius.circular(5),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                AppIcon(missing ? 'alert-circle' : widget.ref.icon,
                    size: size * 0.95, color: fg.withValues(alpha: 0.75)),
                SizedBox(width: size * 0.3),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: sans(size,
                        weight: FontWeight.w500, height: 1.3, color: fg),
                  ),
                ),
                if (state != null)
                  Text(' · $state',
                      maxLines: 1,
                      style: sans(size * 0.92, height: 1.3, color: fg)),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}
