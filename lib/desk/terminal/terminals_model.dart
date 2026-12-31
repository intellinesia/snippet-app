import 'package:xterm/xterm.dart' show Terminal;

/// One row of the Terminal screen.
class DeskTerm {
  const DeskTerm({
    required this.key,
    required this.title,
    required this.terminal,
    required this.running,
    this.folder = '',
    this.activeAt,
    this.sessionId,
    this.sessionTitle = '',
  });

  /// `shell:<id>`, or `session:<session>:<id>`.
  final String key;
  final String title;
  final Terminal terminal;
  final bool running;

  /// Empty when unknown.
  final String folder;
  final DateTime? activeAt;

  /// The session it belongs to; null for a terminal of the machine.
  final String? sessionId;
  final String sessionTitle;

  bool get inSession => sessionId != null;
  String get state => running ? 'Running' : 'Stopped';
}

enum DeskTermFilter {
  all('All'),
  running('Running'),
  stopped('Stopped');

  const DeskTermFilter(this.label);
  final String label;

  bool matches(DeskTerm t) => switch (this) {
        all => true,
        running => t.running,
        stopped => !t.running,
      };
}

typedef DeskTermSection = ({String label, List<DeskTerm> terms});

/// The machine's terminals, then the sessions' own; empty sections are left out.
List<DeskTermSection> deskTermSections(List<DeskTerm> terms,
    {DeskTermFilter filter = DeskTermFilter.all, String query = ''}) {
  final q = query.trim().toLowerCase();
  final shown = [
    for (final t in terms)
      if (filter.matches(t) &&
          '${t.title} ${t.folder} ${t.sessionTitle}'.toLowerCase().contains(q))
        t
  ];
  return [
    for (final (label, inSession) in const [
      ('On this machine', false),
      ('In sessions', true),
    ])
      if (shown.any((t) => t.inSession == inSession))
        (
          label: label,
          terms: [
            for (final t in shown)
              if (t.inSession == inSession) t
          ]
        ),
  ];
}

/// A path with the home folder as `~` and no slash at its end.
String deskTermPath(String path) {
  final p = path
      .trim()
      .replaceFirst(RegExp(r'^(/home/[^/]+|/Users/[^/]+)(?=/|$)'), '~');
  return p.length > 1 ? p.replaceFirst(RegExp(r'/+$'), '') : p;
}

/// The folder as a row shows it: its last two names, or its own under a
/// session.
String deskTermFolder(DeskTerm t) {
  final path = deskTermPath(t.folder);
  final names = path.split('/').where((s) => s.isNotEmpty).toList();
  if (names.isEmpty) return path;
  if (t.inSession) return names.last;
  final under = names.first == '~' ? names.sublist(1) : names;
  return under.length < 2 ? path : under.sublist(under.length - 2).join('/');
}

/// Everything the terminal still holds, without the empty rows under it.
String deskTermOutput(Terminal t) => t.buffer.getText().trimRight();
