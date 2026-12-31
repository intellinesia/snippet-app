import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/desk/desk_seam.dart';
import 'package:snippet/desk/wakes/desktop_wakes.dart';
import 'package:snippet/desk/wakes/wake_editor.dart';
import 'package:snippet/desk/wakes/wakes_model.dart';
import 'package:snippet/models.dart';
import 'package:snippet/theme.dart';
import 'package:snippet/wake_models.dart';

import 'support/wake_fakes.dart';

class _Down extends FakeWakeClient {
  bool down = true;

  @override
  Future<WakeBook> wakeBook({String? owner, String? kind}) async => down
      ? throw 'Failed to list wakes (HTTP 404): {}'
      : await super.wakeBook(owner: owner, kind: kind);
}

class _Refusing extends FakeWakeClient {
  _Refusing(FakeWakeClient from) : super(wakeState: from.wakeState) {
    named.addAll(from.named);
  }
  bool refuse = true;

  Future<T> _or<T>(Future<T> Function() go) async =>
      refuse ? throw Exception('offline') : go();

  @override
  Future<WakeSchedule> setWake(String owner, Map<String, dynamic> body) =>
      _or(() => super.setWake(owner, body));

  @override
  Future<void> patchWake(String id, Map<String, dynamic> body) =>
      _or(() => super.patchWake(id, body));

  @override
  Future<List<WakeRun>> wakeRuns({String? owner, int limit = 10}) =>
      _or(() => super.wakeRuns(owner: owner, limit: limit));
}

FakeWakeClient _client() {
  final c = FakeWakeClient(wakeState: WakeSchedule.fromJson(wakeJson()));
  c.named['digest'] =
      WakeSchedule.fromJson(wakeJson(name: 'digest', enabled: false));
  c.named['sync'] = WakeSchedule.fromJson(
      wakeJson(name: 'sync', lastError: 'The session was busy'));
  c.onceList = [
    OnceWake.fromJson({
      'id': 'f-2',
      'owner': 'lead',
      'owner_kind': 'lead',
      'title': 'Ping again',
      'note': 'See if it is done.',
      'next_run_at': nowSecs + 600,
    }),
  ];
  c.watchList = [
    AgentWatch.fromJson({'id': 'pin', 'owner': 'scout', 'name': 'ci on main'}),
  ];
  return c;
}

void _desk(String name, Future<void> Function(WidgetTester t) body) =>
    testWidgets(name, (t) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      SharedPreferences.setMockInitialValues({});
      freezeWakeClock();
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(1440, 900);
      addTearDown(t.view.reset);
      await body(t);
      await t.pumpWidget(const SizedBox.shrink());
      await t.pump(const Duration(seconds: 1));
      debugDefaultTargetPlatformOverride = null;
    });

/// The tool's list beside its reader, as the shell lays them out.
void _listShown(bool shown) => DeskSeam.instance.stage.value =
    (reader: Rect.zero, listShown: shown, toolOpen: true);

Future<void> _pump(WidgetTester t, FakeWakeClient c, {double scale = 1}) async {
  _listShown(true);
  addTearDown(() => DeskSeam.instance.stage.value = null);
  await t.pumpWidget(MaterialApp(
    theme: buildAppTheme(),
    builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(scale)),
        child: child!),
    home: Scaffold(
      body: Row(children: [
        SizedBox(
          width: 412,
          child: ValueListenableBuilder(
            valueListenable: DeskSeam.instance.toolList,
            builder: (context, tool, _) =>
                tool?.list(context) ?? const SizedBox(),
          ),
        ),
        Expanded(child: DesktopWakes(client: c)),
      ]),
    ),
  ));
  await t.pumpAndSettle();
}

final _reader = find.byKey(const Key('wake-reader'));
Finder _in(Finder where, String text) =>
    find.descendant(of: where, matching: find.text(text));
Finder _row(String key) => find.byKey(ValueKey('wake-row-$key'));

void main() {
  test('failed wakes come first, then today, later, watches and paused',
      () {
    final now = DateTime(2026, 10, 31, 10);
    WakeEntry wake(String id, WakeStatus status,
            {DateTime? next, WakeType type = WakeType.every}) =>
        WakeEntry(
          type: type,
          id: id,
          owner: 'scout',
          ownerKind: 'agent',
          title: id,
          detail: '',
          status: status,
          nextAt: next == null ? null : next.millisecondsSinceEpoch ~/ 1000,
        );
    final sections = wakeSections([
      wake('gone', WakeStatus.fired, type: WakeType.once),
      wake('paused', WakeStatus.paused),
      wake('watch', WakeStatus.watching,
          type: WakeType.watch, next: DateTime(2026, 10, 31, 10, 5)),
      wake('newyear', WakeStatus.pending, next: DateTime(2027, 1, 1)),
      wake('unset', WakeStatus.pending),
      wake('late', WakeStatus.overdue, next: DateTime(2026, 10, 31, 9)),
      wake('tonight', WakeStatus.pending, next: DateTime(2026, 10, 31, 23, 59)),
      wake('early', WakeStatus.pending, next: DateTime(2026, 11, 1, 0, 1)),
      wake('failed', WakeStatus.failed, next: DateTime(2026, 11, 4, 9)),
    ], now);
    expect([
      for (final s in sections) (s.label, s.wakes.map((e) => e.id).join())
    ], [
      ('Failed', 'failed'),
      ('Today', 'latetonight'),
      ('Later', 'newyearearly'),
      ('Not scheduled', 'unset'),
      ('Watching', 'watch'),
      ('Paused', 'paused'),
      ('Finished', 'gone'),
    ]);
  });

  _desk('a failed load says so once, in plain words, with Retry', (t) async {
    final c = _Down();
    await _pump(t, c);
    expect(find.text("Couldn't load wakes"), findsOneWidget);
    expect(find.textContaining('HTTP'), findsNothing);
    c.down = false;
    await t.tap(find.text('Retry'));
    await t.pumpAndSettle();
    expect(find.text("Couldn't load wakes"), findsNothing);
  });

  _desk('the reader shows the wake and only what it allows', (t) async {
    final c = _client();
    var closed = 0;
    DeskSeam.instance.closeListOver = () => closed++;
    addTearDown(() => DeskSeam.instance.closeListOver = null);
    await _pump(t, c);

    await t.tap(_row('every-wake-scout'));
    await t.pumpAndSettle();
    expect(closed, 1);
    expect(_in(_reader, 'Default wake'), findsOneWidget);
    expect(_in(_reader, 'Today, 11:30'), findsOneWidget);
    expect(_in(_reader, 'Weekdays at 09:00'), findsOneWidget);
    expect(_in(_reader, '22:00 to 07:00'), findsOneWidget);
    await t.tap(find.byKey(const Key('wake-toggle')));
    await t.pumpAndSettle();
    expect(c.patches['wake-scout'], {'enabled': false});

    await t.tap(_row('every-wake-scout-sync'));
    await t.pumpAndSettle();
    expect(_in(_reader, 'The session was busy'), findsOneWidget);

    await t.tap(_row('once-f-2'));
    await t.pumpAndSettle();
    expect(_in(_reader, 'See if it is done.'), findsOneWidget);
    expect(find.byKey(const Key('wake-toggle')), findsNothing);
    expect(find.byKey(const Key('wake-edit')), findsNothing);
    expect(_in(_reader, 'Limits'), findsNothing);
    await t.tap(find.byKey(const Key('wake-more')));
    await t.pumpAndSettle();
    await t.tap(find.text('Cancel wake'));
    await t.pumpAndSettle();
    expect(find.text('Cancel \u201cPing again\u201d?'), findsOneWidget);
    await t.tap(find.text('Cancel wake'));
    await t.pumpAndSettle();
    expect(c.deletedWakes, ['f-2']);
    expect(_in(_row('once-f-2'), 'Cancelled'), findsOneWidget);
  });

  _desk('cancelling a repeating wake asks first', (t) async {
    final c = _client();
    await _pump(t, c);
    Future<void> cancel() async {
      final g = await t.startGesture(
          t.getCenter(_row('every-wake-scout-digest')),
          buttons: kSecondaryMouseButton);
      await g.up();
      await t.pumpAndSettle();
      await t.tap(find.text('Cancel wake'));
      await t.pumpAndSettle();
      expect(c.deletedWakes, isEmpty);
    }

    await cancel();
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(c.deletedWakes, isEmpty);
    await cancel();
    await t.tap(find.text('Cancel wake').last);
    await t.pumpAndSettle();
    expect(c.deletedWakes, ['wake-scout-digest']);
  });

  _desk('the editor is named for its wake', (t) async {
    final c = _client();
    c.named['daily-digest'] = WakeSchedule.fromJson(
        {...wakeJson(name: 'daily-digest'), 'title': ''});
    await _pump(t, c);
    for (final (row, title) in [
      ('every-wake-scout-daily-digest', 'Edit daily digest'),
      ('every-wake-scout', 'Edit wake'),
    ]) {
      await t.tap(_row(row));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('wake-edit')));
      await t.pumpAndSettle();
      // It opens as a dialog over the wake, which stays as it was.
      expect(find.byKey(const ValueKey('desk-dialog')), findsOneWidget);
      expect(_reader, findsOneWidget);
      expect(
          _in(find.byKey(const Key('wake-editor')), title), findsOneWidget);
      await t.tap(find.byKey(const Key('wake-cancel')));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('desk-dialog')), findsNothing);
      expect(_reader, findsOneWidget);
    }
  });

  _desk('Save stops on the first wrong field and keeps a refused draft',
      (t) async {
    final c = _Refusing(_client());
    await _pump(t, c);
    await t.tap(_row('every-wake-scout'));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('wake-edit')));
    await t.pumpAndSettle();
    final time = find.descendant(
        of: find.byKey(const Key('wake-value')),
        matching: find.byType(EditableText));
    await t.enterText(time, '29:00');
    await t.tap(find.byKey(const Key('wake-save')));
    await t.pumpAndSettle();
    expect(find.text('Use a time between 00:00 and 23:59.'), findsOneWidget);
    expect(t.widget<EditableText>(time).focusNode.hasFocus, isTrue);
    expect(c.puts, isEmpty);

    await t.enterText(time, '10:30');
    await t.pumpAndSettle();
    expect(find.textContaining('Every weekday at 10:30. Next: '),
        findsOneWidget);
    await t.tap(find.byKey(const Key('wake-save')));
    await t.pumpAndSettle();
    expect(find.textContaining("Couldn't save"), findsOneWidget);
    expect(_in(find.byType(WakeEditor), '10:30'), findsOneWidget);

    // Leaving asks before the draft goes, by Cancel, Escape or a click
    // outside.
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    await t.tap(find.text('Keep editing'));
    await t.pumpAndSettle();
    await t.tapAt(const Offset(4, 4));
    await t.pumpAndSettle();
    await t.tap(find.text('Keep editing'));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('wake-cancel')));
    await t.pumpAndSettle();
    await t.tap(find.text('Keep editing'));
    await t.pumpAndSettle();
    c.refuse = false;
    await t.tap(find.text('Retry'));
    await t.pumpAndSettle();
    expect(c.puts.single['schedule'], 'weekdays 10:30');
    expect(_reader, findsOneWidget);
  });

  _desk('a new wake opens as a dialog, starts in its name and shows selected',
      (t) async {
    final c = _client();
    await _pump(t, c);
    await t.tap(find.byKey(const Key('wake-new')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('desk-dialog')), findsOneWidget);
    expect(find.text('New wake'), findsWidgets);
    final name = find.descendant(
        of: find.byKey(const Key('wake-name')),
        matching: find.byType(EditableText));
    expect(t.widget<EditableText>(name).focusNode.hasFocus, isTrue,
        reason: 'focus starts in the first field');
    // Nothing typed: a click outside closes it without asking.
    await t.tapAt(const Offset(4, 4));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('desk-dialog')), findsNothing);
    expect(find.text('Discard this wake?'), findsNothing);

    await t.tap(find.byKey(const Key('wake-new')));
    await t.pumpAndSettle();
    await t.enterText(name, 'Morning report');
    // Enter creates it, as the button does.
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pumpAndSettle();
    expect(c.puts, isNotEmpty);
    expect(c.puts.last['name'], 'morning-report');
    expect(find.byKey(const ValueKey('desk-dialog')), findsNothing);
    expect(t.takeException(), isNull);
  });

  _desk('the wake dialog scrolls inside itself on a short window', (t) async {
    t.view.physicalSize = const Size(1200, 520);
    await _pump(t, _client());
    await t.tap(find.byKey(const Key('wake-new')));
    await t.pumpAndSettle();
    final box = t.getRect(find.byKey(const ValueKey('desk-dialog')));
    expect(box.top, greaterThanOrEqualTo(16));
    expect(box.bottom, lessThanOrEqualTo(520 - 16));
    expect(find.byKey(const Key('wake-save')).hitTestable(), findsOneWidget,
        reason: 'the buttons stay in view');
    expect(t.takeException(), isNull);
  });

  _desk('a refused pause stays on the wake with Retry', (t) async {
    final c = _Refusing(_client());
    await _pump(t, c);
    await t.tap(_row('every-wake-scout'));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('wake-toggle')));
    await t.pumpAndSettle();
    expect(find.textContaining("Couldn't pause this wake"), findsOneWidget);
    expect(_in(_reader, 'Today, 11:30'), findsOneWidget);
    c.refuse = false;
    await t.tap(find.text('Retry'));
    await t.pumpAndSettle();
    expect(find.textContaining("Couldn't pause"), findsNothing);
    expect(c.patches['wake-scout'], {'enabled': false});
  });

  _desk('runs that fail to load are not called none', (t) async {
    final c = _Refusing(_client());
    await _pump(t, c);
    await t.tap(_row('every-wake-scout'));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('wake-more')));
    await t.pumpAndSettle();
    await t.tap(find.text('Recent runs'));
    await t.pumpAndSettle();
    expect(find.text("Couldn't load runs"), findsOneWidget);
    expect(find.text('No recent runs.'), findsNothing);
    c
      ..refuse = false
      ..runs = sampleRuns();
    await t.tap(find.text('Retry'));
    await t.pumpAndSettle();
    expect(find.text('Two deals stalled'), findsOneWidget);
    expect(find.text('Failed: Session was busy'), findsOneWidget);
  });

  _desk('no wakes', (t) async {
    await _pump(t, FakeWakeClient());
    final page = find.descendant(
        of: find.byType(DesktopWakes), matching: find.text('No wakes yet'));
    expect(find.text('No wakes yet'), findsOneWidget);
    expect(page, findsNothing);
    // A hidden list cannot say it, so the page does.
    _listShown(false);
    await t.pump();
    expect(page, findsOneWidget);
  });

  _desk('nothing clips at 200% text', (t) async {
    await _pump(t, _client(), scale: 2);
    expect(t.takeException(), isNull);
    await t.tap(_row('every-wake-scout'));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  });

  _desk('a session opens the wake it waits on', (t) async {
    final c = _client();
    c.onceList = [
      for (final (id, at) in [('late', 900), ('soon', 300)])
        OnceWake.fromJson({
          'id': id,
          'owner': 'scout',
          'title': 'Look again $id',
          'session_id': 's1',
          'next_run_at': nowSecs + at,
        }),
    ];
    c.named['sync'] = WakeSchedule.fromJson(
        {...wakeJson(name: 'sync'), 'session_id': 's2'});
    final ask = DeskSeam.instance.wake;
    addTearDown(() => ask.value = null);
    ask.value = (session: 's1', at: nowSecs + 899);
    await t.pumpWidget(MaterialApp(
        theme: buildAppTheme(), home: Scaffold(body: DesktopWakes(client: c))));
    await t.pumpAndSettle();
    expect(find.text('Look again late'), findsWidgets);
    expect(find.byType(WakeEditor), findsNothing);
    expect(ask.value, isNull);

    // A repeating wake can be changed, so its editor opens.
    ask.value = (session: 's2', at: 0);
    await t.pumpAndSettle();
    expect(find.byType(WakeEditor), findsOneWidget);
  });
}
