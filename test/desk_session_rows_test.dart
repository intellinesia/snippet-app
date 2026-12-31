import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/api.dart';
import 'package:snippet/desk/desk_list_model.dart';
import 'package:snippet/desk_tokens.dart';
import 'package:snippet/desk/desk_rows.dart';
import 'package:snippet/desk/desk_status_row.dart';
import 'package:snippet/mochi.dart' show AgentMochi;
import 'package:snippet/models.dart';
import 'package:snippet/theme.dart';

class _Machine extends DaemonClient {
  _Machine(String name) : super('http://$name', 't');

  @override
  Future<ServerConfig> getConfig({bool force = false}) async =>
      ServerConfig.fromJson({
        'active': 'opus',
        'profiles': [
          {'name': 'opus', 'provider': 'anthropic', 'active': true},
          {'name': 'gpt', 'provider': 'openai'},
          {'name': 'local', 'provider': 'ollama'},
        ],
      });
}

SessionInfo _session({String? profile, bool running = false}) =>
    SessionInfo.fromJson({
      'id': 's1',
      'title': 'Polish the sidebar',
      'folder': '/home/snippet/snippet-app',
      'last_active': DateTime.now().millisecondsSinceEpoch ~/ 1000 - 120,
      'result_summary': 'Spaced the headings and the rows',
      'running': running,
      if (profile != null) 'profile': profile,
    });

Future<void> _row(WidgetTester t, DaemonClient m, DeskItem item,
    {double width = 340, bool selected = false}) async {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = const Size(420, 200);
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(
    theme: buildAppTheme(),
    home: Material(
      child: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: width,
          child: DeskListRow(
            item: item,
            onOpen: () {},
            selected: selected,
            mark: DeskProfileMark(
                client: m, profile: item.session?.profile, size: 14),
          ),
        ),
      ),
    ),
  ));
  await t.pump();
  await t.pump();
}

void main() {
  setUp(DeskProfileMark.forget);

  testWidgets('a known profile, the default, a deleted one, an unknown one',
      (t) async {
    final m = _Machine('profiles');
    await _row(t, m, DeskItem(key: 'session:s1', title: 'x', session: _session()));
    String? url() => m.baseUrl;
    expect(DeskProfileMark.resolve(url(), 'gpt'),
        (provider: 'openai', gone: false, spoken: 'gpt'));
    expect(DeskProfileMark.resolve(url(), null),
        (provider: 'anthropic', gone: false, spoken: 'Default profile, opus'));
    expect(DeskProfileMark.resolve(url(), 'sonnet-old'),
        (provider: 'sonnet-old', gone: true,
            spoken: 'sonnet-old, no longer set up'));
    expect(DeskProfileMark.resolve(url(), 'local'),
        (provider: 'ollama', gone: false, spoken: 'local'));
  });

  testWidgets('an unknown provider gets a plain mark, a known one its logo',
      (t) async {
    final m = _Machine('marks');
    await _row(t, m,
        DeskItem(key: 'session:s1', title: 'x', session: _session(profile: 'local')));
    expect(find.byKey(const ValueKey('profile-mark-plain')), findsOneWidget);
    await _row(t, m,
        DeskItem(key: 'session:s1', title: 'x', session: _session(profile: 'gpt')));
    expect(find.byKey(const ValueKey('profile-mark')), findsOneWidget);
  });

  testWidgets(
      'a session row: the title at the left edge and the time at the right; '
      'under it the agent, then the model, then the status', (t) async {
    final m = _Machine('row');
    final s = _session(profile: 'opus', running: true);
    await _row(
        t,
        m,
        DeskItem(
            key: 'session:s1',
            title: s.title,
            preview: 'Spaced the headings and the rows',
            faces: const ['cadence'],
            at: s.lastActive,
            session: s));
    final title = t.getRect(find.text('Polish the sidebar'));
    // No icon before the title: it starts at the row's inset.
    expect(title.left, lessThanOrEqualTo(11));
    final time = t.getRect(find.byKey(const ValueKey('row-time')));
    expect((time.center.dy - title.center.dy).abs(), lessThan(2));
    final face = t.getRect(find.byKey(const ValueKey('row-small-face')));
    final mark = t.getRect(find.byKey(const ValueKey('profile-mark')));
    final status = find.descendant(
        of: find.byType(DeskStatusLine), matching: find.byType(RichText));
    final words = t.getRect(status);
    // Face, then model, then status, on the line under the title.
    expect(face.left, lessThanOrEqualTo(title.left + 1));
    expect(face.right, lessThanOrEqualTo(mark.left));
    expect(mark.right, lessThan(words.left));
    expect(face.top, greaterThan(title.bottom - 2));
    // The same height, centred on that line.
    expect(t.widget<AgentMochi>(find.byKey(const ValueKey('row-small-face'))).size, 14);
    expect(t.getSize(find.ancestor(
            of: find.byKey(const ValueKey('profile-mark')),
            matching: find.byType(SizedBox)).first).height, 14);
    expect((face.center.dy - mark.center.dy).abs(), lessThan(1.5));
    expect((mark.center.dy - words.center.dy).abs(), lessThan(2));
    expect(t.widget<RichText>(status).text.toPlainText(), startsWith('Working'));
    expect(find.byType(AgentMochi), findsOneWidget);
  });

  testWidgets('with no agent the model mark leads the line; selected and narrow '
      'rows keep the same order', (t) async {
    final m = _Machine('alone');
    final s = _session(profile: 'gpt');
    final item = DeskItem(
        key: 'session:s1',
        title: s.title,
        preview: 'Spaced the headings and the rows',
        at: s.lastActive,
        session: s);
    await _row(t, m, item);
    final title = t.getRect(find.text('Polish the sidebar'));
    final mark = t.getRect(find.byKey(const ValueKey('profile-mark')));
    expect(mark.left, lessThanOrEqualTo(title.left + 1));
    expect(find.byKey(const ValueKey('row-small-face')), findsNothing);

    await _row(
        t,
        m,
        DeskItem(
            key: 'session:s1',
            title: s.title,
            preview: 'Spaced the headings and the rows',
            faces: const ['cadence'],
            at: s.lastActive,
            session: s),
        width: 240,
        selected: true);
    final face = t.getRect(find.byKey(const ValueKey('row-small-face')));
    final mark2 = t.getRect(find.byKey(const ValueKey('profile-mark')));
    expect(face.right, lessThanOrEqualTo(mark2.left));
    expect(t.takeException(), isNull);
  });

  testWidgets('needs-you and unread stay plain to see', (t) async {
    final m = _Machine('states');
    final s = _session(profile: 'opus');
    await _row(
        t,
        m,
        DeskItem(
            key: 'session:s1',
            title: s.title,
            faces: const ['cadence'],
            unread: true,
            newCount: 2,
            ask: const DeskAsk('Needs your approval', DeskAct.decide,
                detail: 'Run flutter test'),
            session: s));
    final status = t.widget<RichText>(find.descendant(
        of: find.byType(DeskStatusLine), matching: find.byType(RichText)));
    expect(status.text.toPlainText(), 'Needs approval  ·  Run flutter test');
    final time = t.widget<Text>(find.byKey(const ValueKey('row-time')));
    expect(time.data, contains('2'));
    expect(time.style!.color, Desk.listTitleStrong);
  });
}
