import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:snippet/desk/reader/density.dart' show kQuietPhoneRow;
import 'package:snippet/chat/fold_card.dart';
import 'package:snippet/platform.dart';
import 'package:snippet/screens/lead/lead_state.dart';
import 'package:snippet/screens/session_coordination_cards.dart';
import 'package:snippet/theme.dart';
import 'package:snippet/transcript_card.dart';

final _longProse = [
  'The first paragraph explains the answer in ordinary conversational prose, with enough words to wrap naturally in a chat transcript.',
  for (var i = 2; i <= 7; i++)
    'Paragraph $i continues the answer with more detail, keeping the content conversational rather than turning it into a pasted log or tool result.',
  'The final paragraph must be visible without any show more or show less control.',
].join('\n\n');

Future<void> _pumpChatWidget(
  WidgetTester tester,
  Widget child, {
  required TargetPlatform platform,
  required Future<void> Function() verify,
}) async {
  debugDefaultTargetPlatformOverride = platform;
  try {
    final mobile = platform == TargetPlatform.android;
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize =
        mobile ? const Size(390, 844) : const Size(960, 760);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: child,
        ),
      ),
    ));
    await tester.pump();
    await verify();
  } finally {
    debugDefaultTargetPlatformOverride = null;
  }
}

void _expectNoFoldControls() {
  expect(find.text('Show more'), findsNothing);
  expect(find.text('Show less'), findsNothing);
}

/// On phones a card that informs shows its first words, and everything once
/// pressed. On desktop it is all there.
Future<void> _expectOneLineThenAll(WidgetTester tester) async {
  final card = find.byType(FoldCard);
  if (!kMobile) {
    expect(find.textContaining('must be visible'), findsOneWidget);
    return;
  }
  expect(find.byType(CardMarkdownBody), findsNothing);
  expect(tester.getSize(card).height, kQuietPhoneRow);
  await tester.tap(card);
  await tester.pumpAndSettle();
  expect(find.textContaining('must be visible'), findsOneWidget);
  expect(tester.getSize(card).height, greaterThan(400));
  await tester.tapAt(tester.getTopLeft(card) + const Offset(60, 20));
  await tester.pumpAndSettle();
  expect(tester.getSize(card).height, kQuietPhoneRow);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});

  for (final (label, platform) in [
    ('desktop', TargetPlatform.linux),
    ('mobile', TargetPlatform.android),
  ]) {
    testWidgets('an agent message is whole or one press away on $label', (tester) async {
      await _pumpChatWidget(
        tester,
        AgentMessageCard(
          agentId: 'acra',
          body: _longProse,
          outbound: false,
        ),
        platform: platform,
        verify: () async {
          await _expectOneLineThenAll(tester);
        },
      );
    });

    testWidgets('a board message is whole or one press away on $label', (tester) async {
      await _pumpChatWidget(
        tester,
        BoardMessageCard(
          message: BoardMessage(
            threadId: 'task:folding',
            fromId: 'agent:acra',
            fromKind: 'agent',
            body: _longProse,
          ),
        ),
        platform: platform,
        verify: () async {
          await _expectOneLineThenAll(tester);
        },
      );
    });

    testWidgets('spoken transcript prose is not line-clamped on $label',
        (tester) async {
      await _pumpChatWidget(
        tester,
        TranscriptCard(kind: 'Said aloud', body: _longProse),
        platform: platform,
        verify: () async {
          _expectNoFoldControls();
          final text = tester.widget<Text>(find.text(_longProse));
          expect(text.maxLines, isNull);
          expect(
              tester.getSize(find.text(_longProse)).height, greaterThan(100));
        },
      );
    });
  }
}
