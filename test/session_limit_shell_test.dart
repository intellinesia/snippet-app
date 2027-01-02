import 'package:clock/clock.dart' show clock;
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/desk/desk_rows.dart' show deskLimitText;
import 'package:snippet/models.dart' show GitFile;
import 'package:snippet/screens/session.dart' show SessionScreen;
import 'package:snippet/screens/shell_window_bar.dart' show TopWorkspaceTabChip;
import 'package:snippet/widgets.dart' show AppIcon;

import 'support/agent_shell_harness.dart';

final int _now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
final int _reset = _now + 3600;

Map<String, dynamic> _session(String id, String title, String report) => {
      'id': id,
      'title': title,
      'folder': '/w/repo',
      'conversation': '$id.json',
      'status': 'idle',
      'running': false,
      'last_active': _now - 60,
      'finished_at': _now - 30,
      'result_summary': report,
    };

final _limited = find.textContaining('Limit reached, resets');

void _expectExportTab(
    {required bool limited,
    bool knownReset = true,
    bool diff = false,
    int? reset}) {
  final chip = find.byWidgetPredicate((w) =>
      w is TopWorkspaceTabChip &&
      w.tab.sessionId == 's-export' &&
      w.tab.isDiff == diff);
  expect(chip, findsOneWidget);
  final timer =
      find.byWidgetPredicate((w) => w is AppIcon && w.name == 'timer');
  expect(find.descendant(of: chip, matching: timer),
      limited ? findsOneWidget : findsNothing);
  final limit = (resetsAt: knownReset ? reset ?? _reset : null);
  final tooltip = find.byTooltip(limited
      ? RegExp(RegExp.escape(deskLimitText(limit)))
      : RegExp('Limit reached, resets|Stopped at a usage limit'));
  expect(find.descendant(of: chip, matching: tooltip),
      limited ? findsOneWidget : findsNothing);
}

void _event(Map<String, dynamic> frame) {
  for (final s in shellSockets) {
    if (s.uri.path == '/events') s.push(frame);
  }
}

void _status(String status, [Map<String, dynamic>? why]) => _event({
      'session': 's-export',
      'title': 'Add the export button',
      'workspace': '/w/repo',
      'kind': status,
      'status': status,
      if (why != null) 'why': why,
    });

Future<FakeDaemon> _mountRows(
    WidgetTester t, Map<String, dynamic> exportFields) async {
  final daemon = (await t.runAsync(() => FakeDaemon.start(
      extra: (path) => path == '/sessions'
          ? [
              {
                ..._session(
                    's-export', 'Add the export button', 'Export half done'),
                ...exportFields
              },
              _session('s-link', 'Add the settings link', 'Link added'),
            ]
          : null)))!;
  await mountShell(t, daemon);
  expect(find.text('Link added'), findsOneWidget);
  return daemon;
}

Future<FakeDaemon> _mount(WidgetTester t) async {
  final daemon = await _mountRows(t, const {});
  expect(find.text('Export half done'), findsOneWidget);
  expect(_limited, findsNothing);
  return daemon;
}

Future<void> _openExportDiff(WidgetTester t) async {
  final chat = t.widget<SessionScreen>(find.byWidgetPredicate(
      (w) => w is SessionScreen && w.sessionId == 's-export'));
  chat.onOpenDiffTab!(
      GitFile.fromJson({'path': 'export.dart', 'unstaged': true}));
  await settle(t);
}

void main() {
  testWidgets('a cold /sessions limit marks the list and chat but not the diff',
      (t) async {
    await _mountRows(t, {
      'why': {'kind': 'limit', 'resets_at': _reset},
    });
    expect(_limited, findsOneWidget);
    expect(
        find.textContaining(deskLimitText((resetsAt: _reset))), findsOneWidget);
    expect(find.text('Export half done'), findsNothing);

    await t.tap(find.text('Add the export button').first, warnIfMissed: false);
    await settle(t);
    _expectExportTab(limited: true);
    await _openExportDiff(t);
    _expectExportTab(limited: true);
    _expectExportTab(limited: false, diff: true);
    await closeShell(t);
  });

  testWidgets('a cold /sessions limit without a reset shows no reset time',
      (t) async {
    await _mountRows(t, {
      'why': {'kind': 'limit'},
    });
    expect(find.textContaining('Stopped at a usage limit'), findsOneWidget);
    expect(_limited, findsNothing);
    expect(find.text('Export half done'), findsNothing);

    await t.tap(find.text('Add the export button').first, warnIfMissed: false);
    await settle(t);
    _expectExportTab(limited: true, knownReset: false);
    await closeShell(t);
  });

  testWidgets('an open list and tab clear at the reset second', (t) async {
    final at = clock.now().millisecondsSinceEpoch ~/ 1000 + 120;
    await _mountRows(t, {
      'why': {'kind': 'limit', 'resets_at': at},
    });
    await t.tap(find.text('Add the export button').first, warnIfMissed: false);
    await settle(t);
    final until = at * 1000 - clock.now().millisecondsSinceEpoch;
    await t.pump(Duration(milliseconds: until - 1));
    expect(_limited, findsOneWidget);
    _expectExportTab(limited: true, reset: at);
    await t.pump(const Duration(milliseconds: 1));
    expect(_limited, findsNothing);
    _expectExportTab(limited: false);
    await closeShell(t);
  });

  for (final row in {
    'expired limit': {
      'why': {'kind': 'limit', 'resets_at': _now - 10},
    },
    'turn_end': {
      'why': {'kind': 'turn_end'}
    },
    'null': {'why': null},
    'missing': <String, dynamic>{},
  }.entries) {
    testWidgets('a cold idle /sessions row with ${row.key} why stays ordinary',
        (t) async {
      await _mountRows(t, row.value);
      expect(find.text('Export half done'), findsOneWidget);
      expect(_limited, findsNothing);
      expect(find.textContaining('Stopped at a usage limit'), findsNothing);

      await t.tap(find.text('Add the export button').first,
          warnIfMissed: false);
      await settle(t);
      _expectExportTab(limited: false);
      await closeShell(t);
    });
  }

  testWidgets('a session that stops at a limit says so until it runs again',
      (t) async {
    final daemon = await _mount(t);
    int loads() => daemon.requests.where((r) => r == 'GET /sessions').length;

    _status('running');
    await settle(t);
    final before = loads();
    _status('idle', {'kind': 'limit', 'resets_at': _reset});
    await settle(t, 10);
    expect(loads(), greaterThan(before));
    expect(_limited, findsOneWidget);
    expect(find.text('Export half done'), findsNothing);
    expect(find.text('Link added'), findsOneWidget);

    _status('running');
    await settle(t, 2);
    expect(_limited, findsNothing);
    _status('idle', {'kind': 'turn_end'});
    await settle(t, 10);
    expect(_limited, findsNothing);
    expect(find.text('Export half done'), findsOneWidget);
    await closeShell(t);
  });

  testWidgets('a gap in the events drops a limit nobody can vouch for',
      (t) async {
    await _mount(t);
    _status('idle', {'kind': 'limit', 'resets_at': _reset});
    await settle(t, 2);
    expect(_limited, findsOneWidget);
    _event({'kind': 'resync'});
    await settle(t, 10);
    expect(_limited, findsNothing);
    expect(find.text('Export half done'), findsOneWidget);
    await closeShell(t);
  });

  testWidgets('a limited chat keeps its timer without marking its diff',
      (t) async {
    await _mount(t);
    await t.tap(find.text('Add the export button').first, warnIfMissed: false);
    await settle(t);
    _status('idle', {'kind': 'limit', 'resets_at': _reset});
    await settle(t, 10);
    await _openExportDiff(t);
    _expectExportTab(limited: true);
    _expectExportTab(limited: false, diff: true);
    await closeShell(t);
  });

  testWidgets('an open idle tab reflects a live limit until a gap', (t) async {
    await _mount(t);
    await t.tap(find.text('Add the export button').first, warnIfMissed: false);
    await settle(t);
    _expectExportTab(limited: false);

    _status('idle', {'kind': 'limit', 'resets_at': _reset});
    await settle(t, 10);
    _expectExportTab(limited: true);

    _event({'kind': 'resync'});
    await settle(t, 10);
    _expectExportTab(limited: false);

    _status('idle', {'kind': 'limit'});
    await settle(t, 2);
    _expectExportTab(limited: true, knownReset: false);
    _status('running');
    await settle(t, 2);
    _expectExportTab(limited: false);
    await closeShell(t);
  });

  testWidgets('a turn_end refresh keeps the transcript limit in list and tab',
      (t) async {
    final daemon = await _mountRows(t, const {
      'why': {'kind': 'turn_end'},
    });
    int loads() => daemon.requests.where((r) => r == 'GET /sessions').length;
    await t.tap(find.text('Add the export button').first, warnIfMissed: false);
    await settle(t);
    shellSockets.lastWhere((s) => s.uri.path.contains('attach')).push({
      'wire': 'snapshot',
      'revision': 1,
      'status': 'idle',
      'why': {'kind': 'turn_end'},
      'workspace': '/w/repo',
      'title': 'Add the export button',
      'events': [
        {'kind': 'user_input', 'text': 'Add the export button'},
        {'kind': 'assistant_text', 'text': "You've hit your 5-hour limit"},
        {
          'kind': 'limit_reached',
          'profile': 'opus',
          'resets_at': _reset,
          'options': ['sonnet'],
        },
      ],
      'event_count': 3,
      'total_events': 3,
      'event_offset': 0,
    });
    await settle(t);
    expect(_limited, findsOneWidget);
    _expectExportTab(limited: true);

    final before = loads();
    _status('idle', {'kind': 'turn_end'});
    await settle(t, 10);
    expect(loads(), greaterThan(before));
    expect(_limited, findsOneWidget);
    _expectExportTab(limited: true);

    // The open transcript still vouches for it after a gap.
    _event({'kind': 'resync'});
    await settle(t, 10);
    expect(_limited, findsOneWidget);
    _expectExportTab(limited: true);

    _status('running');
    await settle(t, 2);
    expect(_limited, findsNothing);
    _expectExportTab(limited: false);
    _status('idle', {'kind': 'turn_end'});
    await settle(t, 10);
    expect(_limited, findsNothing);
    _expectExportTab(limited: false);
    await closeShell(t);
  });
}
