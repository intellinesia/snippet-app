import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/chat/model/classify_session.dart';

void main() {
  const ping = 'now:\n'
      '  slots: 0/6\n'
      '  model: swe-2.1 (swe-2-1-high); work sessions: opus\n'
      '  active_sessions (inspect unfamiliar recent ones with read.session):\n'
      '  - [Desk cap incident](session:svc/conversations/abc) '
      '[idle 33m, agent, ws:svc]: **The desk spent all 20 calls**\n'
      '  …\n'
      '<desk_events count="1">\n'
      '<event id="ev-1" kind="dm">snippet: hi</event>\n'
      '</desk_events>';

  for (final phone in [false, true]) {
    test('desk "now:" steer is a quiet aside, not a user turn '
        '(phone: $phone)', () {
      final view = classifySession(
          [
            {'kind': 'steer', 'text': ping},
            {'kind': 'user_input', 'text': 'a real user message'},
          ],
          SessionCtx(sessionId: 'inbox-acra', phone: phone));
      final aside = view.items.whereType<AgentReplyItem>().single;
      expect(aside.quiet, isTrue);
      expect(aside.text, contains('active_sessions'));
      expect(aside.text, isNot(contains('desk_events')));
      expect(view.items.whereType<UserTurnItem>().single.text,
          'a real user message');
    });
  }

  test('ordinary steers still render as user turns', () {
    final view = classifySession(
        [
          {'kind': 'steer', 'text': 'now is a fine time to talk'},
        ],
        const SessionCtx(sessionId: 'worker', phone: false));
    expect(view.items.whereType<UserTurnItem>(), hasLength(1));
    expect(view.items.whereType<AgentReplyItem>(), isEmpty);
  });
}
