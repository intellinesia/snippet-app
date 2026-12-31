import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../chat/message_items.dart' show visibleMessageWords;
import '../../desk_tokens.dart';
import '../../theme.dart';
import '../../widgets.dart';
import 'reader_header.dart';

/// Ids of the rows whose text holds every word of [query], oldest first.
List<String> searchHits(Iterable<(String, String)> rows, String query) {
  final words = query.toLowerCase().split(RegExp(r'\s+'))
    ..removeWhere((w) => w.isEmpty);
  if (words.isEmpty) return const [];
  return [
    for (final (id, text) in rows)
      if (words.every(text.toLowerCase().contains)) id,
  ];
}

/// The words of a message a reader can see: text and voice transcripts, not
/// the markers its attachments are stored as.
String searchText(String body) => [
      visibleMessageWords(hideAttachmentMarkers(body)),
      for (final t in audioTranscriptItems(body)) t.text,
    ].join('\n');

/// Find in this chat. The newest match shows first; previous goes back in time.
class ReaderSearch extends ChangeNotifier {
  ReaderSearch({required this.rows, required this.onShow});

  /// The loaded messages as (id, text), oldest first.
  final Iterable<(String, String)> Function() rows;
  final void Function(String id) onShow;

  final TextEditingController field = TextEditingController();
  final FocusNode focus = FocusNode();

  bool _open = false;
  bool get open => _open;
  List<String> _hits = const [];
  int _at = -1;

  int get count => _hits.length;
  int get position => _at + 1;
  String? get current => _at < 0 || _at >= _hits.length ? null : _hits[_at];

  void show() {
    _open = true;
    notifyListeners();
    focus.requestFocus();
  }

  void close() {
    _open = false;
    field.clear();
    _hits = const [];
    _at = -1;
    notifyListeners();
  }

  void changed() {
    _hits = searchHits(rows(), field.text);
    _at = _hits.length - 1;
    _reveal();
  }

  void step(int delta) {
    final was = current;
    // Messages may have arrived or loaded since the last keystroke.
    _hits = searchHits(rows(), field.text);
    if (_hits.isEmpty) {
      _at = -1;
    } else {
      final i = was == null ? -1 : _hits.indexOf(was);
      _at = i < 0 ? _hits.length - 1 : (i + delta) % _hits.length;
    }
    _reveal();
  }

  void _reveal() {
    notifyListeners();
    final id = current;
    if (id != null) onShow(id);
  }

  @override
  void dispose() {
    field.dispose();
    focus.dispose();
    super.dispose();
  }
}

/// The search field that takes over the header while it is open.
class ReaderSearchBar extends StatelessWidget {
  const ReaderSearchBar(
      {super.key, required this.search, this.partial = false});

  final ReaderSearch search;

  /// Older messages are not loaded, so the search cannot see them.
  final bool partial;

  @override
  Widget build(BuildContext context) {
    final quiet = sans(13.5, height: 20 / 13.5, color: Desk.readerHeaderText);
    final typed = search.field.text.trim().isNotEmpty;
    final note = [
      if (typed)
        search.count == 0
            ? 'No matches'
            : '${search.position} of ${search.count}',
      if (partial) 'loaded messages only',
    ].join(', ');
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): search.close,
        const SingleActivator(LogicalKeyboardKey.enter): () => search.step(-1),
        const SingleActivator(LogicalKeyboardKey.enter, shift: true): () =>
            search.step(1),
      },
      child: Row(children: [
        AppIcon('search', size: 16, color: Desk.readerIcon),
        const SizedBox(width: 9),
        Expanded(
          child: TextField(
            key: const ValueKey('reader-search-field'),
            controller: search.field,
            focusNode: search.focus,
            onChanged: (_) => search.changed(),
            cursorColor: AppColors.fg1,
            cursorWidth: 1.5,
            style: sans(14, height: 20 / 14, color: AppColors.fg1),
            decoration: InputDecoration(
              isCollapsed: true,
              border: InputBorder.none,
              hintText: 'Search this chat',
              hintStyle: sans(14, height: 20 / 14, color: Desk.time),
            ),
          ),
        ),
        if (note.isNotEmpty) ...[
          const SizedBox(width: 12),
          Semantics(
              liveRegion: true,
              child: Text('${note[0].toUpperCase()}${note.substring(1)}',
                  style: quiet)),
        ],
        const SizedBox(width: 10),
        ReaderIconButton('chevron-up',
            tooltip: 'Older match',
            onTap: search.count == 0 ? null : () => search.step(-1)),
        ReaderIconButton('chevron-down',
            tooltip: 'Newer match',
            onTap: search.count == 0 ? null : () => search.step(1)),
        ReaderIconButton('x', tooltip: 'Close search', onTap: search.close),
      ]),
    );
  }
}
