import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/models.dart';

void main() {
  group('inbox desk agent resolution', () {
    test('resolves the desk owner when the session-list row is missing', () {
      expect(displayAgentIdForSessionId('inbox-growth', const []), 'growth');
      expect(agentIdFromInboxSessionId('inbox-growth'), 'growth');
    });

    test('resolves the desk owner when payload agent fields are missing', () {
      final desk = SessionInfo.fromJson({'id': 'inbox-growth'});

      expect(desk.displayAgentId, 'growth');
      expect(displayAgentIdForSessionId('inbox-growth', [desk]), 'growth');
    });

    test('normal sessions prefer real display agent metadata', () {
      final session = SessionInfo.fromJson({
        'id': 'project-session',
        'agent_id': 'writer',
        'owner_agent_id': 'snippet',
      });
      final worked = SessionInfo.fromJson({
        'id': 'worked-session',
        'agent_id': 'writer',
        'worker_agent_id': 'runner',
      });

      expect(session.displayAgentId, 'writer');
      expect(
          displayAgentIdForSessionId('project-session', [session]), 'writer');
      expect(worked.displayAgentId, 'runner');
      expect(displayAgentIdForSessionId('worked-session', [worked]), 'runner');
    });

    test('non-desk sessions do not invent an agent when metadata is absent',
        () {
      expect(agentIdFromInboxSessionId('project-session'), isNull);
      expect(displayAgentIdForSessionId('project-session', const []), isNull);
      expect(agentIdFromInboxSessionId('inbox-'), isNull);
    });

    test('resolves normalized and path-shaped inbox ids', () {
      expect(agentIdFromInboxSessionId('inbox/acra'), 'acra');
      expect(agentIdFromInboxSessionId('/tmp/work/inbox-acra'), 'acra');
      expect(agentIdFromInboxSessionId(r'C:\work\inbox-acra'), 'acra');
    });
  });
}
