import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/chat/model/classify_session.dart';
import 'package:snippet/macos_notch.dart';
import 'package:snippet/tool_activity.dart';

// Event-stream matrix for policy skips: tool_call and tool_result arrive as
// separate events, paired by call id when present, else adjacency, else
// first in first out by tool name.

const _safe = 'Skipped: this runs in a work session.';
const _spoken = 'Deploy finished and checks are green.';

Map<String, dynamic> _in(String t) => {'kind': 'user_input', 'text': t};
Map<String, dynamic> _reply(String t) => {'kind': 'assistant_text', 'text': t};
Map<String, dynamic> _call(String tool, Map<String, dynamic> args,
        [String? id]) =>
    {
      'kind': 'tool_call',
      'tool_name': tool,
      'arguments': args,
      if (id != null) 'call_id': id,
    };
Map<String, dynamic> _res(String tool, Map<String, dynamic> result,
        [String? id]) =>
    {
      'kind': 'tool_result',
      'tool_name': tool,
      'result': result,
      if (id != null) 'call_id': id,
    };

const _rejected = {
  'status': 'error',
  'error': {'code': 'policy_rejected', 'message': _safe},
};
const _ok = {
  'status': 'ok',
  'data': {'exit_code': 0, 'stdout': 'done'}
};
const _failed = {
  'status': 'error',
  'data': {'exit_code': 2, 'stdout': ''}
};

Map<String, dynamic> _speak() => _call('speak', {'text': _spoken});
Map<String, dynamic> _bash(String cmd, [String? id]) =>
    _call('bash', {'command': cmd}, id);

List<TranscriptItem> _classify(List<Map<String, dynamic>> events) =>
    classifySession(events, const SessionCtx(sessionId: 's', phone: false))
        .items;

List<String> _said(List<Map<String, dynamic>> events) => [
      for (final i in _classify(events))
        if (i is SpeakItem) i.text
    ];
List<String> _replies(List<Map<String, dynamic>> events) => [
      for (final i in _classify(events))
        if (i is AgentReplyItem) i.text
    ];
List<ToolStep> _steps(List<Map<String, dynamic>> events) => [
      for (final i in _classify(events))
        if (i is ToolRunItem) ...i.steps
    ];

List<Map<String, dynamic>> _notch(List<Map<String, dynamic>> events) =>
    MacosNotch.eventMessages(events);
List<String> _notchSaid(List<Map<String, dynamic>> events) => [
      for (final m in _notch(events))
        if (m['meta'] == 'Said aloud') m['text'] as String
    ];
List<String> _notchReplies(List<Map<String, dynamic>> events) => [
      for (final m in _notch(events))
        if (m['role'] == 'assistant' && m['meta'] != 'Said aloud')
          m['text'] as String
    ];
List<Map<String, dynamic>> _notchRows(List<Map<String, dynamic>> events) => [
      for (final m in _notch(events))
        if (m['role'] == 'activity') m
    ];

void main() {
  // Speech: rejected is never said and never swallows a matching reply.
  final speech = <String, List<Map<String, dynamic>>>{
    'adjacent': [_in('go'), _speak(), _res('speak', _rejected)],
    'interleaved': [
      _in('go'),
      _speak(),
      _bash('make build'),
      _res('bash', _ok),
      _res('speak', _rejected),
    ],
    'by call id, out of order': [
      _in('go'),
      _call('speak', {'text': 'other words'}, 's1'),
      _call('speak', {'text': _spoken}, 's2'),
      _res('speak', _rejected, 's2'),
      _res('speak', const {'status': 'ok'}, 's1'),
    ],
  };
  for (final e in speech.entries) {
    final events = [...e.value, _reply(_spoken)];
    final prefixed = [...e.value, _reply('$_spoken More detail follows.')];
    test('classify: rejected speech, ${e.key}', () {
      expect(_said(events), isNot(contains(_spoken)));
      expect(_replies(events), [_spoken]);
      expect(_replies(prefixed), ['$_spoken More detail follows.']);
    });
    test('notch: rejected speech, ${e.key}', () {
      expect(_notchSaid(events), isNot(contains(_spoken)));
      expect(_notchReplies(events), contains(_spoken));
      expect(
          _notchReplies(prefixed), contains('$_spoken More detail follows.'));
    });
  }

  // Speech that was said keeps its echo dedup.
  final said = <String, List<Map<String, dynamic>>>{
    'adjacent': [
      _in('go'),
      _speak(),
      _res('speak', const {'status': 'ok'})
    ],
    'interleaved': [
      _in('go'),
      _speak(),
      _bash('make build'),
      _res('bash', _ok),
      _res('speak', const {'status': 'ok'}),
    ],
    'result not in yet': [_in('go'), _speak()],
  };
  for (final e in said.entries) {
    final events = [...e.value, _reply(_spoken)];
    final prefixed = [...e.value, _reply('$_spoken More detail follows.')];
    test('classify: said speech dedups, ${e.key}', () {
      expect(_said(events), [_spoken]);
      expect(_replies(events), isEmpty);
      expect(_replies(prefixed), ['More detail follows.']);
    });
    test('notch: said speech dedups, ${e.key}', () {
      expect(_notchSaid(events), [_spoken]);
      expect(_notchReplies(events), isEmpty);
      expect(_notchReplies(prefixed), ['More detail follows.']);
    });
  }

  // Ordinary tools: a rejected call shows no subject and is not live.
  final rejectedBash = <String, List<Map<String, dynamic>>>{
    'adjacent': [
      _in('go'),
      _bash('SENTINEL_CMD --x'),
      _res('bash', _rejected),
    ],
    'interleaved': [
      _in('go'),
      _bash('SENTINEL_CMD --x'),
      _call('read_file', {'path': 'a.txt'}),
      _res('read_file', const {'status': 'ok'}),
      _res('bash', _rejected),
    ],
    'by call id, out of order': [
      _in('go'),
      _bash('make build', 'b1'),
      _bash('SENTINEL_CMD --x', 'b2'),
      _res('bash', _rejected, 'b2'),
      _res('bash', _ok, 'b1'),
    ],
  };
  for (final e in rejectedBash.entries) {
    test('classify: rejected bash, ${e.key}', () {
      final steps = _steps(e.value);
      final skip = steps.where((s) => s.skipped).toList();
      expect(skip, hasLength(1));
      expect(toolSentence(skip.single), 'Skipped a command');
      for (final s in steps) {
        expect(toolSentence(s), isNot(contains('SENTINEL')));
      }
    });
    test('notch: rejected bash, ${e.key}', () {
      final rows = _notchRows(e.value);
      expect(rows.map((r) => r['text']), contains('Skipped a command'));
      for (final r in rows) {
        expect(r['text'], isNot(contains('SENTINEL')));
        expect(r['live'], isFalse);
      }
    });
  }

  test('notch: call id pairing keeps the ordinary success', () {
    final rows = _notchRows(rejectedBash['by call id, out of order']!);
    expect(rows.map((r) => r['text']),
        containsAll(['Ran make build', 'Skipped a command']));
  });

  test('classify: call id pairing keeps the ordinary success', () {
    final steps = _steps(rejectedBash['by call id, out of order']!);
    final ok = steps.singleWhere((s) => !s.skipped);
    expect(toolSentence(ok), 'Ran make build');
    expect(ok.failed, isFalse);
  });

  // Ordinary error and success, and a live call before its result.
  test('notch: ordinary error and success read as finished', () {
    final rows = _notchRows([
      _in('go'),
      _bash('make fail'),
      _res('bash', _failed),
      _bash('make ok'),
      _res('bash', _ok),
    ]);
    expect(rows.map((r) => r['text']), ['Ran make fail', 'Ran make ok']);
    expect(rows.every((r) => r['live'] == false), isTrue);
  });

  test('classify: ordinary error and success unchanged', () {
    final steps = _steps([
      _in('go'),
      _bash('make fail'),
      _res('bash', _failed),
      _bash('make ok'),
      _res('bash', _ok),
    ]);
    expect(steps.map((s) => s.failed), [true, false]);
    expect(steps.map(toolSentence), ['Ran make fail', 'Ran make ok']);
  });

  test('notch: a call before its result stays live', () {
    final rows = _notchRows([_in('go'), _bash('make build')]);
    expect(rows.single['live'], isTrue);
    expect(rows.single['text'], 'Running make build');
  });

  // Mixed id streams: an id'd result pairs only with its own call, and an
  // id-less or orphan result never takes a call reserved for another.
  group('mixed ids and orphan results', () {
    final cases = <String, List<Map<String, dynamic>>>{
      'acra: no id, B, ok(A), rejected(B)': [
        _in('go'),
        _bash('make build'),
        _bash('SENTINEL_CMD --x', 'B'),
        _res('bash', _ok, 'A'),
        _res('bash', _rejected, 'B'),
      ],
      'conflicting id result then own rejection': [
        _in('go'),
        _bash('SENTINEL_CMD --x', 'A'),
        _res('bash', _ok, 'B'),
        _res('bash', _rejected, 'A'),
      ],
      'id-less result before the reserved rejection': [
        _in('go'),
        _bash('SENTINEL_CMD --x', 'A'),
        _res('bash', _ok),
        _res('bash', _rejected, 'A'),
      ],
    };
    for (final e in cases.entries) {
      test('classify: ${e.key}', () {
        final steps = _steps(e.value);
        expect(steps.where((s) => s.skipped).map(toolSentence),
            ['Skipped a command']);
        for (final s in steps) {
          expect(toolSentence(s), isNot(contains('SENTINEL')));
        }
      });
      test('notch: ${e.key}', () {
        final rows = _notchRows(e.value);
        expect(rows.map((r) => r['text']), contains('Skipped a command'));
        for (final r in rows) {
          expect(r['text'], isNot(contains('SENTINEL')));
        }
        expect(
            rows.singleWhere((r) => r['text'] == 'Skipped a command')['live'],
            isFalse);
      });
    }

    test('classify: acra example leaves the id-less call open, not rejected',
        () {
      final steps = _steps(cases['acra: no id, B, ok(A), rejected(B)']!);
      final build =
          steps.singleWhere((s) => toolSentence(s).contains('make build'));
      expect(build.skipped, isFalse);
      expect(build.running, isTrue);
    });
    test('notch: acra example leaves the id-less call open, not rejected', () {
      final rows = _notchRows(cases['acra: no id, B, ok(A), rejected(B)']!);
      expect(rows.map((r) => r['text']),
          ['Running make build', 'Skipped a command']);
      expect(rows.map((r) => r['live']), [true, false]);
    });

    final orphanReject = [
      _in('go'),
      _bash('make build'),
      _res('bash', _rejected, 'X'),
    ];
    test('classify: an orphan id\'d rejection never skips an id-less call', () {
      final build = _steps(orphanReject)
          .singleWhere((s) => toolSentence(s).contains('make build'));
      expect(build.skipped, isFalse);
      expect(build.running, isTrue);
    });
    test('notch: an orphan id\'d rejection never skips an id-less call', () {
      final rows = _notchRows(orphanReject);
      expect(rows.single['text'], 'Running make build');
      expect(rows.single['live'], isTrue);
    });

    final otherTool = [
      _in('go'),
      _bash('make build'),
      _res('read_file', _rejected),
    ];
    test('classify: a result of another tool never finishes a pending call',
        () {
      final build = _steps(otherTool)
          .singleWhere((s) => toolSentence(s).contains('make build'));
      expect(build.skipped, isFalse);
      expect(build.running, isTrue);
    });
    test('notch: a result of another tool never finishes a pending call', () {
      expect(_notchRows(otherTool).single['text'], 'Running make build');
    });

    final unclaimed = [
      _in('go'),
      _bash('make build', 'A'),
      _res('bash', _ok),
    ];
    test('classify: an id-less result pairs with an unclaimed id call', () {
      expect(_steps(unclaimed).map(toolSentence), ['Ran make build']);
    });
    test('notch: an id-less result pairs with an unclaimed id call', () {
      expect(_notchRows(unclaimed).map((r) => r['text']), ['Ran make build']);
    });

    final speech = [
      _in('go'),
      _call('speak', {'text': _spoken}, 'S'),
      _res('speak', _ok, 'X'),
      _res('speak', _rejected, 'S'),
      _reply(_spoken),
    ];
    test('classify: rejected speech with an orphan ok is not said', () {
      expect(_said(speech), isEmpty);
      expect(_replies(speech), [_spoken]);
    });
    test('notch: rejected speech with an orphan ok is not said', () {
      expect(_notchSaid(speech), isEmpty);
      expect(_notchReplies(speech), [_spoken]);
    });
  });
}
