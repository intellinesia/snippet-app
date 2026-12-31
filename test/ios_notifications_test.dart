import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/notifications.dart';

void main() {
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  test('an approval on iOS stacks by session, offers its actions, breaks Focus',
      () {
    final d = sessionNotificationDetails(
        payload: {
          'session': 's1',
          'attention': {'type': 'approval', 'text': 'flutter test'},
        },
        title: 'Fix unread badge',
        body: 'Run flutter test?',
        kind: 'waiting');
    final ios = d.iOS!;
    expect(ios.threadIdentifier, 's1');
    expect(ios.categoryIdentifier, 'approval');
    expect(ios.interruptionLevel, InterruptionLevel.timeSensitive);
    expect(d.macOS!.categoryIdentifier, 'approval');
  });

  test('a finished run on iOS arrives quietly', () {
    final d = sessionNotificationDetails(
        payload: {'session': 's1'},
        title: 'Fix unread badge',
        body: 'Done',
        kind: 'done');
    expect(d.iOS!.interruptionLevel, InterruptionLevel.passive);
    expect(d.iOS!.presentSound, isFalse);
    expect(d.iOS!.categoryIdentifier, 'message');
  });

  test('a call prompt on iOS carries its Take notes and Ignore actions', () {
    final d = callPromptDetails(timeoutMs: 1000);
    expect(d.iOS!.categoryIdentifier, 'call');
    expect(d.iOS!.interruptionLevel, InterruptionLevel.timeSensitive);
  });
}
