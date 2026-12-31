import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/api.dart';
import 'package:snippet/chat/chat_faces.dart';
import 'package:snippet/chat/event_line.dart';
import 'package:snippet/chat/lane_lines.dart';
import 'package:snippet/chat/message_body.dart';
import 'package:snippet/chat/model/step.dart';
import 'package:snippet/chat/quiet_tile.dart';
import 'package:snippet/chat/woke_row.dart';
import 'package:snippet/desk/approval_card.dart';
import 'package:snippet/desk/reader/density.dart';
import 'package:snippet/desk/reader/picture_stack.dart';
import 'package:snippet/desk/reader/reader_bubble.dart';
import 'package:snippet/desk/reader/work_log.dart' show RunTag, WorkFold;
import 'package:snippet/desk/work_mark.dart';
import 'package:snippet/models.dart' show ArtifactInfo;
import 'package:snippet/transcript.dart' show ActivityFold, DenseToolRow;
import 'package:snippet/theme.dart';
import 'package:snippet/turn_changes_card.dart';
import 'package:snippet/widgets.dart';

// Every kind of row in a desktop transcript, in each layout (a group with
// faces, a chat with one agent, a session's plain text), on the same edges:
// one text edge for words, icons in the margin just before it, one right
// edge for the agent's rows with the round icons beyond it, and the three
// shared gaps. A new kind of row added here can't drift.

ToolStep _bash(String c, {int code = 0}) => ToolStep(
    tool: 'bash',
    args: {'command': c},
    result: {
      'status': 'ok',
      'data': {'exit_code': code, 'stdout': code == 0 ? 'ok' : 'Expected: 1'}
    },
    startMs: 1000,
    endMs: 4000);

ToolStep _step(String tool, Map<String, Object?> args) => ToolStep(
    tool: tool,
    args: args,
    result: const {'status': 'ok', 'data': <String, Object?>{}},
    startMs: 1000,
    endMs: 2000);

class _Previews extends DaemonClient {
  _Previews() : super('http://previews', 't');

  @override
  Future<Map<String, dynamic>?> resolveArtifactCard(String ref) async => {
        'id': 's1/notes',
        'kind': 'document',
        'subkind': 'markdown',
        'title': 'Release notes',
        'rev': 1,
        'session_id': 's1',
        'artifact_id': 'notes',
      };

  @override
  Future<List<ArtifactInfo>> artifacts(String session) async => [
        ArtifactInfo.fromJson({
          'id': 'notes',
          'kind': 'markdown',
          'title': 'Release notes',
          'versions': [
            {'n': 1, 'url': '/artifact-file/notes/1'}
          ],
        })
      ];

  @override
  Future<String> artifactText(String signedPath) async =>
      '- Faster sidebar\n- Plain headings';
}

const double _width = 800;

Widget _rows({required bool plain}) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ReaderBubble(
            name: 'Snippet',
            mine: false,
            faceId: 'snippet',
            // A session's agent writes plain text; its icons sit beside its
            // last line when that leaves room.
            boxed: !plain,
            lastLine: plain ? (_) => 120 : null,
            trailing: RunTag(
                key: const ValueKey('marks'),
                // A wide group: several kinds, a failure and a long count.
                steps: [
                  _bash('make test', code: 1),
                  _step('read', {'path': 'lib/a.dart'}),
                  _step('grep', {'pattern': 'rows'}),
                  _step('web_fetch', {'url': 'https://example.com'}),
                  _step('edit', {'path': 'lib/b.dart'}),
                  for (var i = 0; i < 10; i++) _bash('make $i'),
                ],
                open: false,
                run: 'marks',
                onTap: () {}),
            child: Text('Agent message ' * 30, key: const ValueKey('said'))),
        // A message's items: tiles on the text edge, whatever carries them.
        ReaderBubble(
            name: 'Snippet',
            mine: false,
            faceId: 'snippet',
            firstOfRun: false,
            boxed: !plain,
            child: ChatMessageWithAttachments(
                key: const ValueKey('row-items'),
                client: DaemonClient('http://edges', 't'),
                body: 'Here are the results.',
                mine: false,
                eventId: 'e1',
                meta: const [
                  {
                    'id': 'n',
                    'kind': 'note',
                    'ref': 'sha256:n.md',
                    'title': 'What I checked',
                    'attach': true
                  },
                  {
                    'id': 'l',
                    'kind': 'note',
                    'ref': 'sha256:l.md',
                    'title': 'A name that is far too long to fit on one line of '
                        'a tile, so it has to wrap and then stop',
                    'attach': true
                  },
                ])),
        // The live line: the working mark starts on the text edge, where
        // the message box starts, and its words follow it.
        AgentEdge(
          child: WorkFold(
              key: const ValueKey('row-live'),
              steps: [
                ToolStep(
                    tool: 'bash',
                    args: const {'command': 'make test'},
                    startMs: 1000)
              ],
              running: true,
              open: false,
              onTap: () {}),
        ),
        AgentEdge(
          child: EventLine(
              key: const ValueKey('row-note'),
              lead: AppIcon('info', size: 14),
              words: const [TextSpan(text: 'Lead denied a push')]),
        ),
        const AgentEdge(
          child: WokeRow(
              key: ValueKey('row-woke'),
              label: 'Woke on schedule',
              time: 'Thu 14:43',
              parts: [
                ('Changed', ['Plan the retention guard \u00b7 done'])
              ]),
        ),
        AgentEdge(
          child: EventLine(
              key: const ValueKey('row-aloud'),
              lead: AppIcon('volume', size: 14),
              words: const [TextSpan(text: 'Said aloud')],
              body: const Text('Morning. The plan is finished.')),
        ),
        AgentEdge(
          child: LaneNoteLine(
              key: const ValueKey('row-lane'),
              icon: 'layers',
              name: 'Section headers',
              preview: 'Should the headers stay pinned?',
              asked: true,
              body: const Text('Should the headers stay pinned?')),
        ),
        AgentEdge(
          child: ActivityFold(
            rows: [DenseToolRow(_bash('make'), key: const ValueKey('a'))],
            running: false,
            open: true,
            onTap: () {},
          ),
        ),
        const AgentEdge(
          child: TurnChangesCard(event: {
            'status': 'done',
            'add': 3,
            'del': 1,
            'total_files': 1,
            'files': [
              {'path': 'lib/a.dart', 'add': 3, 'del': 1}
            ]
          }),
        ),
        AgentEdge(
          child: ApprovalCard(
            inStep: true,
            words: (
              title: 'Run this command?',
              reason: 'Push the branch',
              command: 'git push',
              secrets: const <String>[],
              count: null,
              at: 0,
            ),
            footer: ApprovalFooter(start: true, onDecide: (_) {}),
          ),
        ),
      ],
    );

void main() {
  for (final (name, faces, plain) in [
    ('a group, with faces', true, false),
    ('a chat with one agent', false, false),
    ('a session, plain text', false, true),
  ]) {
    testWidgets('every row kind sits on the edges in $name', (t) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      SharedPreferences.setMockInitialValues({});
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(1000, 1600);
      addTearDown(t.view.reset);
      final origin = GlobalKey();
      late TranscriptGrid grid;
      await t.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.only(left: 60),
            child: Align(
              alignment: Alignment.topLeft,
              child: ChatFaces(
                show: faces,
                plain: plain,
                child: Builder(builder: (context) {
                  grid = TranscriptGrid.of(context);
                  return SizedBox(key: origin, width: _width, child: _rows(plain: plain));
                }),
              ),
            ),
          ),
        ),
      ));
      await t.pump(const Duration(milliseconds: 400));
      final left = t.getTopLeft(find.byKey(origin)).dx;
      double x(Finder f) => t.getTopLeft(f.first).dx - left;
      double cx(Finder f) => t.getCenter(f.first).dx - left;

      // Words: a message's words start on the text edge; a quiet line's
      // follow its icon, which starts on the message box's edge.
      final saidWords = {
        'name': find.text('Snippet'),
        'message': find.byKey(const ValueKey('said')),
      };
      for (final MapEntry(key: kind, value: f) in saidWords.entries) {
        expect(f, findsWidgets, reason: kind);
        expect(x(f), closeTo(grid.text, 0.5),
            reason: '$kind starts off the text edge in $name');
      }
      final quiet = {
        'note': find.textContaining('Lead denied', findRichText: true),
        'wake': find.textContaining('Woke on schedule', findRichText: true),
        'what a wake changed':
            find.textContaining('Plan the retention', findRichText: true),
        'said aloud': find.textContaining('Said aloud', findRichText: true),
        'what was said': find.textContaining('Morning.', findRichText: true),
        'lane': find.textContaining('Section headers', findRichText: true),
        'files changed': find.textContaining('changed', findRichText: true),
        'ask': find.textContaining('Push the branch', findRichText: true),
      };
      for (final MapEntry(key: kind, value: f) in quiet.entries) {
        expect(f, findsWidgets, reason: kind);
        expect(x(f), closeTo(grid.afterIcon, 0.5),
            reason: '$kind’s words are off the icon rows’ line in $name');
      }
      // Nothing starts left of the message box: no words, icon or mark.
      // Only an agent's face, in a chat that shows faces, may.
      for (final type in [RichText, AppIcon, WorkMark]) {
        for (final e in find
            .descendant(of: find.byKey(origin), matching: find.byType(type))
            .evaluate()) {
          final b = e.renderObject;
          if (b is! RenderBox || !b.hasSize || b.size.isEmpty) continue;
          final at = b.localToGlobal(Offset.zero).dx - left;
          final what = e.widget is RichText
              ? (e.widget as RichText).text.toPlainText()
              : e.widget is AppIcon
                  ? 'icon ${(e.widget as AppIcon).name}'
                  : 'working mark';
          expect(at, greaterThanOrEqualTo(grid.card - 0.5),
              reason: '"$what" starts left of the message box in $name');
        }
      }
      // An item's tile starts on that edge too, under the words it came with.
      expect(x(find.text('Here are the results.')), closeTo(grid.text, 0.5));
      final tiles = find.byType(QuietTile);
      expect(tiles, findsNWidgets(2));
      for (var i = 0; i < 2; i++) {
        final tile = t.getRect(tiles.at(i));
        expect(tile.left - left, closeTo(grid.text, 0.5),
            reason: 'an item tile starts off the text edge in $name');
        expect(tile.right - left, lessThanOrEqualTo(grid.right(_width)),
            reason: 'an item tile runs past the right edge in $name');
      }
      // The working line's mark is a row's first mark, and it starts on the
      // text edge, never out in the margin; its words come after it.
      final live = find.descendant(
          of: find.byKey(const ValueKey('row-live')),
          matching: find.byType(WorkMark));
      expect(live, findsOneWidget);
      expect(x(live), closeTo(grid.iconStart, 0.5),
          reason: 'the working mark leaves the box edge in $name');
      expect(x(find.byKey(const ValueKey('live-line-words'))),
          closeTo(grid.afterIcon, 0.5));
      // The approval's mark is the same still mark, on the box edge.
      final ask = find.byKey(const ValueKey('work-mark-waiting'));
      expect(ask, findsOneWidget);
      expect(x(ask), closeTo(grid.iconStart, 0.5));
      // Icons: on the message box's edge, before their words.
      for (final icon in ['info', 'volume', 'file-diff']) {
        final f = find.byWidgetPredicate((w) => w is AppIcon && w.name == icon);
        expect(f, findsWidgets, reason: icon);
        expect(cx(f), closeTo(grid.icon, 0.5),
            reason: '$icon off the icon line in $name');
      }
      // Right edge: every row's right side ends on the message box's right
      // edge, where a bubble's round icons and count end: a row's time, its
      // chevron, its count and its buttons. Nothing runs past it.
      final right = grid.right(_width);
      for (final key in ['row-note', 'row-woke', 'row-aloud', 'row-lane']) {
        expect(t.getTopRight(find.byKey(ValueKey(key))).dx - left,
            lessThanOrEqualTo(_width + 0.5),
            reason: '$key runs past the box\u2019s right edge in $name');
      }
      for (final (what, f) in [
        ('the wake\u2019s time', find.text('Thu 14:43')),
        ('Deny', find.text('Deny')),
        ('the lane\u2019s chevron',
            find.descendant(
                of: find.byKey(const ValueKey('row-lane')),
                matching: find.byWidgetPredicate(
                    (w) => w is AppIcon && w.name.contains('chevron')))),
      ]) {
        expect(f, findsWidgets, reason: what);
        final r = t.getRect(f.last).right - left;
        // Text ends on the edge; a button's or an icon's box may hold its
        // own few points of padding inside it.
        expect(r, closeTo(_width, what == 'Deny' ? 14 : 6),
            reason: '$what is off the box\u2019s right edge in $name');
      }
      for (final e in find
          .descendant(of: find.byKey(origin), matching: find.byType(RichText))
          .evaluate()) {
        final b = e.renderObject;
        if (b is! RenderBox || !b.hasSize || b.size.isEmpty) continue;
        expect(b.localToGlobal(Offset(b.size.width, 0)).dx - left,
            lessThanOrEqualTo(_width + 0.5),
            reason: '"${(e.widget as RichText).text.toPlainText()}" runs past the right edge in $name');
      }
      final marks = t.getRect(find.byKey(const ValueKey('marks')));
      expect(marks.right - left, closeTo(_width, 0.5), reason: 'marks edge');
      final said = t.getRect(find.byKey(const ValueKey('said')));
      expect(marks.top, lessThan(said.bottom),
          reason: 'the round icons sit beside the message, not under it');
      expect(said.right - left, lessThanOrEqualTo(right + 0.5),
          reason: 'the message runs past the agent\u2019s right edge');
      if (!plain) {
        // A long bubble reaches that edge, however wide its icons beside.
        final bubble = find
            .ancestor(
                of: find.byKey(const ValueKey('said')),
                matching: find.byType(DecoratedBox))
            .first;
        expect(t.getRect(bubble).right - left, closeTo(right, 0.5),
            reason: 'a long bubble stops short of the edge in $name');
      }
      debugDefaultTargetPlatformOverride = null;
    });
  }

  for (final (name, faces) in [('a group', true), ('one agent', false)]) {
    for (final body in ['Look.', 'A longer message about the picture. ' * 8]) {
      testWidgets(
          'an item with a preview is centred in its ${body.length < 9 ? 'short' : 'long'} message, no name under it, in $name',
          (t) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
        SharedPreferences.setMockInitialValues({});
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = const Size(1000, 1200);
        addTearDown(t.view.reset);
        await t.pumpWidget(MaterialApp(
          theme: buildAppTheme(),
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: ChatFaces(
                show: faces,
                plain: false,
                child: SizedBox(
                  width: _width,
                  child: ReaderBubble(
                      name: 'Snippet',
                      mine: false,
                      faceId: faces ? 'snippet' : null,
                      child: ChatMessageWithAttachments(
                          key: const ValueKey('said'),
                          client: _Previews(),
                          body: body,
                          mine: false,
                          eventId: 'e1',
                          meta: const [
                            {
                              'id': 'p',
                              'kind': 'artifact',
                              'ref': 'artifact:s1/notes@1',
                              'title': 'Release notes',
                              'attach': true
                            }
                          ])),
                ),
              ),
            ),
          ),
        ));
        for (var i = 0; i < 6; i++) {
          await t.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 10)));
          await t.pump(const Duration(milliseconds: 200));
        }
        final stack = t.getRect(find.byType(PictureStack));
        final card = t.getRect(find.byKey(const ValueKey('preview-markdown')));
        final bubble = t.getRect(find
            .ancestor(
                of: find.byKey(const ValueKey('said')),
                matching: find.byType(DecoratedBox))
            .first);
        expect(card.width, lessThan(stack.width - 40));
        expect(card.center.dx, closeTo(bubble.center.dx, 1));
        expect(find.text('Release notes'), findsNothing);
        debugDefaultTargetPlatformOverride = null;
      });
    }
  }

  test('every gap between two rows is one of the three shared gaps', () {
    const kinds = [null, ...RowKind.values];
    for (final a in kinds) {
      for (final b in RowKind.values) {
        final g = rowGap(a, b);
        expect([0.0, kGapSmall, kGapMedium, kGapLarge], contains(g),
            reason: '$a then $b');
        if (a != null) expect(g, isNot(0.0), reason: '$a then $b');
      }
    }
  });

  test('no layout puts an icon left of the message box', () {
    for (final g in [
      TranscriptGrid.faces,
      TranscriptGrid.flat,
      TranscriptGrid.plain
    ]) {
      expect(g.iconStart, g.card);
      expect(g.iconStart, greaterThanOrEqualTo(g.bubbleLeft));
      expect(g.afterIcon, g.iconStart + 16 + kInlineIconGap);
    }
  });
}
