import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/app_activity.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final activity = AppActivity.instance;
  tearDown(activity.debugReset);

  test('a desktop poll slows when unfocused, stops when hidden, and runs '
      'at once on return', () {
    fakeAsync((async) {
      activity.debugReset();
      var ticks = 0;
      final poll = ActivityPoll(const Duration(seconds: 5), (_) => ticks++,
          mobile: false);

      async.elapse(const Duration(seconds: 20));
      expect(ticks, 4);

      activity.setLifecycle(AppLifecycleState.inactive);
      async.elapse(const Duration(seconds: 60));
      expect(ticks, 6, reason: 'unfocused: every 30 s');

      activity.setLifecycle(AppLifecycleState.hidden);
      async.elapse(const Duration(minutes: 5));
      expect(ticks, 6, reason: 'hidden: no polls');

      activity.setLifecycle(AppLifecycleState.resumed);
      async.elapse(Duration.zero);
      expect(ticks, greaterThanOrEqualTo(7), reason: 'back: polls at once');

      poll.cancel();
      final after = ticks;
      async.elapse(const Duration(minutes: 1));
      expect(ticks, after);
      expect(poll.isActive, isFalse);
    });
  });

  test('a desktop poll slows once nobody has touched the app for two minutes',
      () {
    fakeAsync((async) {
      activity.debugReset();
      activity.noteInput();
      var ticks = 0;
      final poll = ActivityPoll(const Duration(seconds: 5), (_) => ticks++,
          mobile: false);
      async.elapse(const Duration(minutes: 2));
      expect(activity.idle, isTrue);
      final atIdle = ticks;
      async.elapse(const Duration(minutes: 1));
      expect(ticks - atIdle, 2, reason: 'idle: every 30 s');

      activity.noteInput();
      expect(activity.idle, isFalse);
      async.elapse(const Duration(seconds: 10));
      expect(ticks - atIdle, greaterThanOrEqualTo(4));
      poll.cancel();
    });
  });

  test('a phone poll keeps its interval whatever the lifecycle', () {
    fakeAsync((async) {
      activity.debugReset();
      var ticks = 0;
      final poll = ActivityPoll(const Duration(seconds: 5), (_) => ticks++,
          mobile: true);
      activity.setLifecycle(AppLifecycleState.hidden);
      async.elapse(const Duration(seconds: 20));
      expect(ticks, 4);
      poll.cancel();
    });
  });

  testWidgets('desktop animations stop while the window is unfocused',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    activity.debugReset();
    late BuildContext inner;
    await tester.pumpWidget(ActivityTickerScope(
      child: Builder(builder: (c) {
        inner = c;
        return const SizedBox();
      }),
    ));
    expect(TickerMode.valuesOf(inner).enabled, isTrue);

    activity.setLifecycle(AppLifecycleState.inactive);
    await tester.pump();
    expect(TickerMode.valuesOf(inner).enabled, isFalse);

    activity.setLifecycle(AppLifecycleState.resumed);
    await tester.pump();
    expect(TickerMode.valuesOf(inner).enabled, isTrue);
    debugDefaultTargetPlatformOverride = null;
  });
}
