import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/api.dart';
import 'package:snippet/coordination/coordination_thread_state.dart';
import 'package:snippet/models.dart';
import 'package:snippet/swr.dart';

class _Client extends DaemonClient {
  _Client() : super('http://localhost:1', 't');
  int calls = 0;

  @override
  final deviceEvents = DeviceEventHub.local();

  @override
  Future<List<CoordinationEvent>> coordinationEvents(String threadId,
      {int afterSequence = 0, int limit = 100}) async {
    calls++;
    return const [];
  }
}

void main() {
  testWidgets('attachLive refreshes on a 45 s timer until disposed',
      (tester) async {
    final client = _Client();
    final state = CoordinationThreadState(client: client, threadId: 't');
    state.attachLive();
    await tester.pump(const Duration(seconds: 44));
    expect(client.calls, 0);
    await tester.pump(const Duration(seconds: 2));
    expect(client.calls, 1);
    state.attachLive();
    await tester.pump(const Duration(seconds: 46));
    expect(client.calls, 2);
    state.dispose();
    await tester.pump(const Duration(seconds: 100));
    expect(client.calls, 2);
  });

  testWidgets('a delivery receipt does not blank the message it names',
      (tester) async {
    final client = _Client();
    final state = CoordinationThreadState(client: client, threadId: 't');
    state.attachLive();
    client.deviceEvents.add({
      'kind': 'coordination_event',
      'event': {
        'event_id': 'e1',
        'thread_id': 't',
        'sequence': 3,
        'event_type': 'message.posted',
        'actor_kind': 'human',
        'actor_id': 'human',
        'created_at': '2026-12-31T15:00:00Z',
        'payload': {'body': 'Note'},
      },
    });
    client.deviceEvents.add({
      'kind': 'coordination_event',
      'event': {
        'event_id': 'e1',
        'thread_id': 't',
        'event_type': 'direct_message.delivered',
      },
    });
    await tester.pump();
    expect(state.visibleEvents.single.body, 'Note');
    expect(state.visibleEvents.single.sequence, 3);
    state.dispose();
  });
}
