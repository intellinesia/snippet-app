import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/models.dart';
import 'package:snippet/session_status_updates.dart';

SessionInfo row(String status) =>
    SessionInfo.fromJson({'id': 's', 'status': status});

void main() {
  test('cold list and tabs agree on the latest stop reason', () {
    final updates = SessionStatusUpdates();
    final reset = DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600;
    final why = {'kind': 'limit', 'resets_at': reset};
    void reload(Map<String, dynamic>? reason, LimitStop? expected,
        {int? since, bool running = false}) {
      final rows = [
        SessionInfo.fromJson({
          'id': 's',
          'status': 'idle',
          'running': running,
          'why': reason,
        }),
      ];
      updates.merge(rows, since: since ?? updates.revision);
      expect(rows.single.limit, expected);
      expect(updates.limitFor('s'), expected);
    }

    reload(why, (resetsAt: reset));
    reload(null, null);
    reload({'kind': 'limit'}, (resetsAt: null));
    reload({'kind': 'turn_end'}, null);
    reload(why, null, running: true);
    final before = updates.revision;
    updates.record('s', 'running');
    updates.record('s', 'idle');
    reload(why, null, since: before);
    updates.record('s', 'idle', limit: (resetsAt: reset));
    reload(null, (resetsAt: reset));
    reload({'kind': 'turn_end'}, null);
  });

  test('fresh list retires pre-fetch idle and running statuses', () {
    final updates = SessionStatusUpdates();
    for (final old in ['idle', 'running']) {
      updates.record('s', old);
      final revision = updates.revision;
      final rows = [row(old == 'idle' ? 'running' : 'idle')];
      updates.merge(rows, since: revision);
      expect(rows.single.status, old == 'idle' ? 'running' : 'idle');
    }
  });

  test('slow list preserves only concurrent updates, then reconciles', () {
    final updates = SessionStatusUpdates();
    final revision = updates.revision;
    updates.record('s', 'running');
    updates.record('s', 'waiting_for_input');
    final rows = [row('idle')];
    updates.merge(rows, since: revision);
    expect(rows.single.status, 'waiting_for_input');
    final fresh = [row('idle')];
    updates.merge(fresh, since: updates.revision);
    expect(fresh.single.status, 'idle');
  });

  test('instance clear discards concurrent updates', () {
    final updates = SessionStatusUpdates();
    final revision = updates.revision;
    updates.record('s', 'running');
    updates.clear();
    final rows = [row('idle')];
    updates.merge(rows, since: revision);
    expect(rows.single.status, 'idle');
  });

  test('optimistic running wins over old state until attach acknowledges', () {
    final idle = HarnessState.fromJson({'status': 'idle'});
    expect(sessionDisplayStatus(idle, true), 'running');
    expect(sessionDisplayStatus(idle, false), 'idle');
    final waiting = HarnessState.fromJson({'status': 'waiting_for_input'});
    expect(sessionDisplayStatus(waiting, false), 'waiting_for_input');
  });
}
