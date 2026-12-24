import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/chat/fold_card.dart';
import 'package:snippet/chat/brief_disclosure.dart';
import 'package:snippet/chat/group_notice.dart';
import 'package:snippet/chat/system_notice.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/lead/lead_state.dart';
import 'package:snippet/screens/session_coordination_cards.dart'
    show AgentMessageCard, DirectMessageCard, MissionEnvelopeCard;
import 'package:snippet/platform.dart';
import 'package:snippet/theme.dart';
import 'package:snippet/transcript.dart';
import 'package:snippet/widgets.dart' show MarkdownBody;

const _flatBrief = 'GOAL: Make notification handoffs easier to read. '
    'CONSTRAINTS: Keep the native behavior and leave existing routing intact. '
    'ALREADY KNOWN: The current cards are cramped on mobile. '
    'METHOD: Use `flutter test` for the regression; preserve https://example.invalid/spec. '
    'RULES: Do not change submitted task text. '
    'DELIVERABLE: Send the exact reproduction and tests to Lead.';

const _markdownBrief = '''
Check the unread indicator without changing its behavior.

- Keep the existing route.
- Verify the phone and desktop layouts.
- Include a clear reproduction.

```text
RULES: content inside code is not a header
```

Send the results to Lead and keep this project note intact.
''';

Future<void> _pump(
  WidgetTester t,
  Widget child, {
  TargetPlatform platform = TargetPlatform.linux,
  Size viewport = const Size(1500, 800),
  double scale = 1,
}) async {
  debugDefaultTargetPlatformOverride = platform;
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = viewport;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    MaterialApp(
      theme: buildAppTheme(),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: Scaffold(
        body: SingleChildScrollView(
          child: Padding(padding: const EdgeInsets.all(12), child: child),
        ),
      ),
    ),
  );
  await t.pump();
}

final _card = find.byType(FoldCard);

// Desktop shows it all from the start.
Future<void> _toggle(WidgetTester t) async {
  if (!kMobile) return;
  await t.tapAt(t.getTopLeft(_card) + const Offset(60, 20));
  await t.pumpAndSettle();
}

void main() {
  for (final platform in [TargetPlatform.linux, TargetPlatform.android]) {
    testWidgets(
      'Lead task unfolds its exact brief and stays readable on ${platform.name}',
      (t) async {
        final mobile = platform == TargetPlatform.android;
        String? copied;
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(SystemChannels.platform, (
          call,
        ) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String?;
          }
          return null;
        });
        addTearDown(
          () =>
              messenger.setMockMethodCallHandler(SystemChannels.platform, null),
        );
        final semantics = t.ensureSemantics();
        try {
          final parsed = parseMissionEnvelope(
            '<lead_task task_id="work-1" title="Polish handoffs"><scope>$_flatBrief</scope></lead_task>',
          )!;
          await _pump(
            t,
            MissionEnvelopeCard(envelope: parsed),
            platform: platform,
            viewport: mobile ? const Size(360, 800) : const Size(1500, 800),
            scale: mobile ? 2 : 1,
          );
          expect(find.textContaining('Polish handoffs'), findsOneWidget);
          expect(find.byType(CardMarkdownBody),
              mobile ? findsNothing : findsOneWidget);
          // No buttons inside the card: the brief itself opens and closes.
          expect(find.byType(TextButton), findsNothing);
          expect(find.text('Show full brief'), findsNothing);
          final show = _card;
          expect(show, findsOneWidget);
          if (mobile)
            expect(t.getSize(show).height, greaterThanOrEqualTo(48));
          await _toggle(t);
          await t.pumpAndSettle();

          final md = t.widget<MarkdownBody>(find.byType(MarkdownBody));
          expect(
            md.data,
            contains('**CONSTRAINTS:** Keep the native behavior'),
          );
          expect(md.data, contains('**ALREADY KNOWN:** The current cards'));
          expect(md.data, contains('**DELIVERABLE:** Send the exact'));
          expect(md.data, contains('`flutter test`'));
          expect(md.data, contains('https://example.invalid/spec'));
          expect(md.selectable, isTrue);
          expect(t.takeException(), isNull);

          if (mobile) {
            await t.longPressAt(t.getTopLeft(_card) + const Offset(60, 20));
          } else {
            await t.tapAt(t.getTopLeft(_card) + const Offset(60, 12),
                buttons: kSecondaryButton);
          }
          await t.pump();
          expect(copied, _flatBrief);
          await _toggle(t);
          await t.pumpAndSettle();
          expect(find.byType(CardMarkdownBody),
              mobile ? findsNothing : findsOneWidget);
          expect(_card, findsOneWidget);
          await t.pump(const Duration(seconds: 4));
          await t.pumpAndSettle();
        } finally {
          semantics.dispose();
          debugDefaultTargetPlatformOverride = null;
        }
      },
    );
  }

  testWidgets(
    'typed inter-agent handoff keeps Markdown and short notes unchanged',
    (t) async {
      try {
        await _pump(
          t,
          const Column(
            children: [
              DirectMessageCard(
                message: DirectMessage(
                  threadId: 'work',
                  fromId: 'rook',
                  fromKind: 'agent',
                  messageKind: 'handoff_note',
                  body: _markdownBrief,
                ),
              ),
              HandoffNotice(
                event: {
                  'from': 'rook',
                  'to': 'moss',
                  'note': 'Take over the last check.',
                },
              ),
            ],
          ),
        );
        expect(
          find.textContaining('Take over the last check.'),
          findsOneWidget,
        );
        expect(_card, findsOneWidget);
        await _toggle(t);
        await t.pumpAndSettle();
        final body =
            t.widget<MarkdownBody>(find.byType(MarkdownBody).first);
        expect(body.data, _markdownBrief.trim());
        expect(t.takeException(), isNull);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    },
  );

  testWidgets(
      'a completed handoff reveals the authored continuation, not routing instructions',
      (t) async {
    try {
      final notice = parseSystemNotice(
        '<handoff from="rook" by="Lead"><handoff_brief>$_markdownBrief</handoff_brief>'
        '<request_note>Continue the graphics check.</request_note>'
        '<note>You now own this session. Internal routing instruction.</note></handoff>',
      )!;
      await _pump(t, SystemNoticeLine(notice: notice));
      expect(find.textContaining('Handed over by Lead'), findsOneWidget);
      expect(_card, findsOneWidget);
      await _toggle(t);
      await t.pumpAndSettle();
      final body = t.widget<MarkdownBody>(find.byType(MarkdownBody).last);
      expect(body.data, _markdownBrief.trim());
      expect(
          find.textContaining('Internal routing instruction.'), findsNothing);
      expect(t.takeException(), isNull);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets(
      'an agent handoff renders the authored brief before fallback notes',
      (t) async {
    try {
      await _pump(
          t,
          const AgentMessageCard(
            agentId: 'rook',
            outbound: false,
            body:
                '<handoff from="rook"><handoff_brief>$_markdownBrief</handoff_brief>'
                '<handoff_note>Fallback note.</handoff_note>'
                '<note>Internal routing instruction.</note></handoff>',
          ));
      expect(_card, findsOneWidget);
      await _toggle(t);
      await t.pumpAndSettle();
      final body = t.widget<MarkdownBody>(find.byType(MarkdownBody));
      expect(body.data, _markdownBrief.trim());
      expect(find.textContaining('Fallback note.'), findsNothing);
      expect(
          find.textContaining('Internal routing instruction.'), findsNothing);
      expect(t.takeException(), isNull);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  test('only explicit long handoffs get a group disclosure', () {
    CoordinationEvent event(String kind, String text) =>
        CoordinationEvent.fromJson({
          'event_type': 'group.post',
          'payload': {'kind': kind, 'body': text},
        });
    expect(groupHandoffBrief(event('note', _flatBrief)), isNull);
    expect(groupHandoffBrief(event('handoff_note', 'Check this.')), isNull);
    expect(groupHandoffBrief(event('handoff_note', _flatBrief)), _flatBrief);
  });

  testWidgets(
      'a task.pass event keeps the measured handover visible and structured',
      (t) async {
    const transfer = 'rook passed the turn to moss.\n'
        'Done: Confirmed the unread badge clear and verified the notification route.\n'
        'Next: Run the small Android background test, then report what changed.\n'
        'Risks: iOS is not verified on hardware.\n'
        'Look at: lib/notifications.dart\n'
        'Changed in that turn (measured): lib/notifications.dart\n'
        "It is moss's turn. When your part is done, task.pass or task.report.";
    final lease = CoordinationEvent.fromJson({
      'event_type': 'task.lease_transferred',
      'thread_id': 'task:work-1',
      'payload': {
        'from_agent_id': 'rook',
        'to_agent_id': 'moss',
        'task_id': 'work-1',
        'body': transfer,
      },
    });
    expect(groupHandoffBrief(lease), transfer);
    try {
      await _pump(
          t,
          GroupNotice(
            text: transfer,
            kind: groupNoticeKind(lease),
            handoffBrief: groupHandoffBrief(lease),
            fromAgent: 'rook',
            toAgent: 'moss',
          ));
      expect(find.textContaining('rook passed the turn to moss.'), findsOneWidget);
      await _toggle(t);
      await t.pumpAndSettle();
      final body = t.widget<MarkdownBody>(find.byType(MarkdownBody));
      expect(body.data, transfer);
      expect(body.softLineBreak, isTrue);
      expect(t.takeException(), isNull);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
