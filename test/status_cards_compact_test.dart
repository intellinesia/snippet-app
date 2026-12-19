import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/chat/model/classify_session.dart';
import 'package:snippet/chat/model/transcript_item.dart';
import 'package:snippet/chat/state_card.dart';
import 'package:snippet/theme.dart';

const _line = "You've hit your 5-hour limit · resets 1:30pm (UTC)";

SessionView _view(List<Map<String, dynamic>> events) => classifySession(events,
    const SessionCtx(sessionId: 's', phone: true, sessionRunning: false));
List<TranscriptItem> _items(List<Map<String, dynamic>> events) =>
    _view(events).items;

/// Limit chatter folds into one line, and the state cards stay compact.
void main() {
  test('provider limit lines go when a limit card or switch follows', () {
    final items = _items([
      {'kind': 'user_input', 'text': 'go'},
      {'kind': 'assistant_text', 'text': _line},
      {'kind': 'assistant_text', 'text': _line},
      {'kind': 'limit_reached', 'profile': 'opus', 'resets_at': 0},
      {'kind': 'profile_switched', 'from': 'opus', 'to': 'astra'},
    ]);
    expect(items.whereType<AgentReplyItem>(), isEmpty);
    expect(items.whereType<NoticeItem>(), isEmpty);
    // The limit was handled by the switch, so only the switch line stays.
    expect(items.whereType<LimitItem>(), isEmpty);
    expect(items.whereType<SignalItem>(), hasLength(1));
  });

  test('a lone provider limit line is one note above the composer', () {
    final view = _view([
      {'kind': 'user_input', 'text': 'go'},
      {'kind': 'assistant_text', 'text': _line},
      {'kind': 'assistant_text', 'text': _line},
    ]);
    expect(view.items.whereType<AgentReplyItem>(), isEmpty);
    expect(view.items.whereType<NoticeItem>(), isEmpty);
    final notes = view.above.whereType<NoticeItem>().toList();
    expect(notes, hasLength(1));
    expect(notes.single.kind, NoticeKind.limit);
  });

  test('an open limit card sits above the composer, and a wait replaces it',
      () {
    final open = _view([
      {'kind': 'user_input', 'text': 'go'},
      {'kind': 'limit_reached', 'profile': 'opus', 'resets_at': 0},
    ]);
    expect(open.items.whereType<LimitItem>(), isEmpty);
    expect(open.above.whereType<LimitItem>(), hasLength(1));
    final waiting = _view([
      {'kind': 'user_input', 'text': 'go'},
      {'kind': 'limit_reached', 'profile': 'opus', 'resets_at': 0},
      {'kind': 'limit_wait', 'profile': 'opus', 'resets_at': 0},
    ]);
    expect(waiting.above, isEmpty);
    expect(waiting.items.whereType<LimitItem>(), isEmpty);
    expect(waiting.limitWait?.profile, 'opus');
  });

  test('ordinary replies that mention a limit stay replies', () {
    final items = _items([
      {'kind': 'user_input', 'text': 'go'},
      {
        'kind': 'assistant_text',
        'text': 'The rate limit on that API is 60 a minute.'
      },
    ]);
    expect(items.whereType<AgentReplyItem>(), hasLength(1));
  });

  testWidgets('a state card with one action is a single compact row',
      (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    SharedPreferences.setMockInitialValues({});
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(393, 852);
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
        body: Align(
          alignment: Alignment.topCenter,
          child: TranscriptStateCard(
            key: const ValueKey('card'),
            glyph: 'stop',
            title: 'Duke stopped and needs you',
            detail: 'Your weekly usage quota has been exhausted. Visit the '
                'usage page to buy more or turn on auto reload. (×2)',
            actions: [StateCardAction('Retry', primary: true, onTap: () {})],
          ),
        ),
      ),
    ));
    final card = t.getRect(find.byKey(const ValueKey('card')));
    final retry = t.getRect(find.byType(StateCardAction));
    // Retry sits beside the text, and the card is barely taller than it.
    expect(retry.right, greaterThan(card.right - 80));
    expect((retry.center.dy - card.center.dy).abs(), lessThan(2));
    // Title and two lines of detail, no room for a button row.
    expect(card.height, lessThan(80));
    expect(retry.height, greaterThanOrEqualTo(48));
    // Long detail shows two lines; a tap opens the rest.
    final short = card.height;
    await t.tap(find.textContaining('weekly usage'));
    await t.pumpAndSettle();
    expect(t.getRect(find.byKey(const ValueKey('card'))).height,
        greaterThan(short));
    debugDefaultTargetPlatformOverride = null;
  });
}
