import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/models.dart';
import 'package:snippet/settled_sessions.dart';

SessionInfo _s(String id, {bool settled = false, int? at, int active = 0}) =>
    SessionInfo.fromJson({
      'id': id,
      'title': 'Chat $id',
      'last_active': active,
      'settled': settled,
      if (at != null) 'settled_at': at,
    });

void main() {
  test('parses settled fields and tolerates absence', () {
    final a = SessionInfo.fromJson({
      'id': 'a',
      'settled': true,
      'settled_at': 1000,
      'idle_secs': 42,
      'cache': 'cold',
    });
    expect(a.settled, isTrue);
    expect(a.settledAt, 1000);
    expect(a.idleSecs, 42);
    expect(a.cache, 'cold');
    final b = SessionInfo.fromJson({'id': 'b', 'settled_at': null});
    expect(b.settled, isFalse);
    expect(b.settledAt, isNull);
    expect(b.idleSecs, 0);
    expect(b.cache, 'warm');
  });

  test('parses keep_awake and labels the menu item', () {
    final on = SessionInfo.fromJson({'id': 'a', 'keep_awake': true});
    final off = SessionInfo.fromJson({'id': 'b'});
    expect(on.keepAwake, isTrue);
    expect(off.keepAwake, isFalse);
    expect(
        splitSettled([
          SessionInfo.fromJson(
              {'id': 'k', 'keep_awake': true, 'settled': true})
        ]).settled.length,
        1);
  });

  test('splitSettled separates and orders settled by settle time', () {
    final r = splitSettled([
      _s('m1', active: 5),
      _s('s1', settled: true, at: 100),
      _s('m2', active: 9),
      _s('s2', settled: true, at: 200),
    ]);
    expect(r.main.map((s) => s.id), ['m1', 'm2']);
    expect(r.settled.map((s) => s.id), ['s2', 's1']);
  });
}
