import '../../platform.dart';
import '../../screens/settings_pages.dart';
import '../../screens/settings_panel.dart' show SettingsPage;
import '../../theme.dart' show kFontChoice;

/// One row of a Settings page that search and the command palette can open.
/// [label] is the row's own text, which is how the page finds it.
typedef SettingsPlace = ({
  SettingsPage page,
  String group,
  String label,
  String words,
});

final List<SettingsPlace> kSettingsPlaces = [
  if (kCanNotify)
    _at(SettingsPage.general, 'Notifications', 'Notifications', 'alerts'),
  _at(SettingsPage.models, 'Behaviour', "Keep a task's model", 'profile'),
  _at(SettingsPage.accounts, '', 'API keys', 'jev gemini classifier'),
  _at(SettingsPage.webSearch, '', 'Exa search', 'key internet'),
  _at(SettingsPage.voice, 'Attention', 'Profile', 'microphone listening'),
  _at(SettingsPage.voice, '', 'Speech recognition',
      'transcription deepgram assemblyai'),
  _at(SettingsPage.voice, 'Replies', 'Reply voice', 'rime deepgram speak'),
  _at(SettingsPage.voice, 'Replies', 'Speech speed', 'fast slow'),
  _at(SettingsPage.voice, 'Replies', 'Ends after silence', 'pause'),
  _at(SettingsPage.voice, 'Voice classifier', 'Use Jev for Voice', 'consent'),
  _at(SettingsPage.voice, 'Voice notes', 'Voice notes', 'dictation'),
  _at(SettingsPage.voice, 'Voice notes', 'Longest note', 'length limit'),
  _at(SettingsPage.voice, 'Recording', 'Snooze', 'pause'),
  _at(SettingsPage.voice, 'Recording', 'Keep recordings', 'retention delete'),
  _at(SettingsPage.appearance, 'Appearance', 'Colour mode',
      'color theme light dark'),
  _at(SettingsPage.appearance, 'Reading', 'Text width', 'measure chat wide'),
  _at(SettingsPage.appearance, 'Reading', 'Reduce motion', 'animations'),
  if (kFontChoice) ...[
    _at(SettingsPage.appearance, 'Type', 'Interface font', 'typeface'),
    _at(SettingsPage.appearance, 'Type', 'Code font', 'typeface monospace'),
  ],
];

SettingsPlace _at(SettingsPage p, String group, String label, String words) =>
    (page: p, group: group, label: label, words: words);

/// A page, or one [row] on it.
class SettingsFound {
  const SettingsFound(this.page, this.label, this.where, {this.row});
  final SettingsPage page;
  final String label;
  final String where;
  final String? row;
}

/// Every page and row [query] names, the ones it names outright first.
List<SettingsFound> findSettings(String query) {
  final asked = _words(query);
  if (asked.isEmpty) return const [];
  final hits = <(int, SettingsFound)>[];
  void look(SettingsFound f, String words) {
    final label = _words(f.label),
        where = _words(f.where),
        more = _words(words);
    var worst = 0;
    for (final w in asked) {
      final rank = label.any((l) => l.startsWith(w))
          ? 0
          : label.any((l) => l.contains(w))
              ? 1
              : where.any((l) => l.startsWith(w))
                  ? 2
                  : more.any((l) => l.startsWith(w))
                      ? 3
                      : w.length >= 4 && label.any((l) => _nearly(w, l))
                          ? 4
                          : w.length >= 4 &&
                                  [...where, ...more].any((l) => _nearly(w, l))
                              ? 5
                              : null;
      if (rank == null) return;
      if (rank > worst) worst = rank;
    }
    hits.add((worst, f));
  }

  for (final (group, rows) in kSettingsGroups) {
    for (final r in rows) {
      final name = settingsPageLabel(r.page);
      look(SettingsFound(r.page, name, group),
          settingsPageKeywords(r.page).join(' '));
      for (final p in kSettingsPlaces) {
        if (p.page != r.page) continue;
        look(
            SettingsFound(
                r.page, p.label, p.group.isEmpty ? name : '$name, ${p.group}',
                row: p.label),
            p.words);
      }
    }
  }
  return [
    for (var rank = 0; rank < 6; rank++)
      for (final (r, f) in hits)
        if (r == rank) f
  ];
}

List<String> _words(String text) => text
    .toLowerCase()
    .replaceAll("'", '')
    .split(RegExp(r'[^a-z0-9]+'))
    .where((w) => w.isNotEmpty)
    .toList();

/// One letter wrong, missing, extra or swapped with its neighbour.
bool _nearly(String a, String b) {
  final gap = a.length - b.length;
  if (gap.abs() > 1) return false;
  var i = 0;
  while (i < a.length && i < b.length && a[i] == b[i]) {
    i++;
  }
  String rest(String s, int from) => from >= s.length ? '' : s.substring(from);
  if (gap > 0) return rest(a, i + 1) == rest(b, i);
  if (gap < 0) return rest(a, i) == rest(b, i + 1);
  return rest(a, i + 1) == rest(b, i + 1) ||
      (i + 1 < a.length &&
          a[i] == b[i + 1] &&
          a[i + 1] == b[i] &&
          rest(a, i + 2) == rest(b, i + 2));
}
