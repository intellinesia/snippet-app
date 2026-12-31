import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:snippet/desk/reader/density.dart';
import 'package:snippet/chat/ask_kit.dart';
import 'package:snippet/screens/session.dart';

Map<String, dynamic> question() => {
      'questions': [
        {
          'id': 'q1',
          'text': 'Pick one.',
          'answer_kind': {
            'kind': 'single_choice',
            'choices': const [
              {'value': 'a', 'label': 'Alpha'},
              {'value': 'b', 'label': 'Beta'},
            ],
          },
        },
      ],
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  void useLinux() {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
  }

  testWidgets('Enter approves only from the focused button', (tester) async {
    useLinux();
    final sent = <Map<String, dynamic>>[];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ApprovalBar(
          events: const [
            {
              'kind': 'approval_request',
              'tool_name': 'bash',
              'summary': 'echo hi',
              'index': 1,
              'total': 1,
            },
          ],
          onSend: sent.add,
        ),
      ),
    ));
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(sent, isEmpty);

    Focus.of(tester.element(find.text('Approve'))).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(sent.single['kind'], 'approve');
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('an inactive question bar neither takes nor keeps focus',
      (tester) async {
    useLinux();
    Widget bar(bool active) => MaterialApp(
          home: Scaffold(
            body: QuestionBar(
                question: question(), active: active, onSend: (_) {}),
          ),
        );
    bool insideQuestion() => FocusManager.instance.primaryFocus?.context
            ?.findAncestorWidgetOfExactType<QuestionBar>() !=
        null;

    await tester.pumpWidget(bar(false));
    await tester.pump();
    expect(insideQuestion(), isFalse);

    await tester.pumpWidget(bar(true));
    await tester.pump();
    await tester.pump();
    expect(insideQuestion(), isTrue);

    await tester.pumpWidget(bar(false));
    await tester.pump();
    expect(insideQuestion(), isFalse);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('digits typed into a free answer do not pick a choice',
      (tester) async {
    useLinux();
    final sent = <Object?>[];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: QuestionBar(question: question(), onSend: sent.add),
      ),
    ));
    await tester.pump();
    await tester.tap(find.text(
        kTightChat ? 'Type your own answer' : 'Write your own answer…'));
    await tester.pump();
    await tester.tap(find.byType(TextField));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.digit2);
    await tester.pump();

    if (kTightChat) {
      // A pick sends at once on the tight grid: nothing went, and the box
      // is still there.
      expect(sent, isEmpty);
      expect(find.byType(TextField), findsOneWidget);
    } else {
      final beta = tester
          .widgetList<AskChoiceRow>(find.byType(AskChoiceRow))
          .firstWhere((p) => p.label == 'Beta');
      expect(beta.selected, isFalse);
    }
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('an answer that did not send stays and can be sent again',
      (tester) async {
    useLinux();
    final sent = <Object?>[];
    Future<void> show({required bool failed}) =>
        tester.pumpWidget(MaterialApp(
          home: Scaffold(
            body: QuestionBar(
                question: question(),
                failed: failed,
                onSend: (m) => sent.add(m['value'])),
          ),
        ));
    await show(failed: false);
    await tester.pump();
    await tester.tap(find.text('Beta'));
    await tester.pump();
    // One question with answers to tap: the tap sends it.
    if (!kTightChat) {
      await tester.tap(find.text('Send'));
      await tester.pump();
    }
    expect(sent, hasLength(1));

    await show(failed: true);
    await tester.pump();
    expect(find.text("Couldn't send your answer. It is still here."),
        findsOneWidget);
    await tester.tap(find.text('Retry'));
    await tester.pump();
    expect(sent, hasLength(2));
    expect(sent.last, sent.first);
    debugDefaultTargetPlatformOverride = null;
  });
}
