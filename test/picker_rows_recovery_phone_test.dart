import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/api.dart';
import 'package:snippet/models.dart';
import 'package:snippet/pins.dart';
import 'package:snippet/screens/accounts_screen.dart';
import 'package:snippet/screens/mobile_home/agent_pin_sheet.dart';
import 'package:snippet/screens/mobile_home/everyone_switcher.dart';
import 'package:snippet/screens/new_session_draft.dart';
import 'package:snippet/screens/new_session_picker.dart';
import 'package:snippet/screens/routing_screen.dart';
import 'package:snippet/theme.dart';

class _Daemon extends DaemonClient {
  _Daemon() : super('https://daemon.invalid', 'test-token');
  bool configFails = false;
  bool saveFails = false;
  final saves = <List<String>>[];

  @override
  Future<ServerConfig> getConfig({bool force = false}) async {
    if (configFails) throw Exception('offline');
    return ServerConfig.fromJson({
      'profiles': [
        for (final n in ['opus', 'mini'])
          {'name': n, 'provider': 'anthropic', 'model': n},
      ],
      'routing': {
        'lanes': ['opus', 'mini'],
      },
    });
  }

  @override
  Future<void> setRouting(String route, List<String> profiles) async {
    saves.add(profiles);
    if (saveFails) throw Exception('rejected');
  }

  @override
  Future<Map<String, List<Account>>> getAccounts() async => {
        'chatgpt': [
          Account.fromJson({'id': 'a', 'label': 'Work', 'active': true}),
          Account.fromJson({'id': 'b', 'label': 'Home'}),
        ],
        'xai': [],
        'claude-code': [],
        'devin': [],
      };

  @override
  Future<FsListing> fs(String? path) async {
    final dir = (path == null || path.isEmpty) ? '/home/me' : path;
    return FsListing.fromJson({
      'path': dir,
      'entries': [
        if (dir == '/home/me')
          {'name': 'code', 'path': '$dir/code', 'is_dir': true},
      ],
    });
  }

  @override
  Future<RepoWorktrees> worktrees(String folder) async =>
      throw Exception('none');

  @override
  Future<List<SessionInfo>> sessions({String? folder, int? limit}) async =>
      const [];
}

Future<void> _pump(WidgetTester t, Widget home) async {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = const Size(393, 852);
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(theme: buildAppTheme(), home: home));
  await t.pumpAndSettle();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('a rejected route save offers Retry at the route', (t) async {
    final d = _Daemon()..saveFails = true;
    await _pump(t, Scaffold(body: RoutingScreen(client: d)));
    await t.tap(find.text('mini').first);
    await t.pumpAndSettle();
    expect(find.textContaining('fallback 1: mini'), findsOneWidget);
    expect(find.text('Already last'), findsOneWidget);
    await t.tap(find.text('Make primary'));
    await t.pumpAndSettle();
    expect(find.text('Not saved'), findsOneWidget);
    d.saveFails = false;
    await t.ensureVisible(find.text('Retry'));
    await t.tap(find.text('Retry'));
    await t.pumpAndSettle();
    expect(d.saves.last, ['mini', 'opus']);
    expect(find.text('Not saved'), findsNothing);
    await t.pump(const Duration(seconds: 10));
  });

  testWidgets('the account menu names the account and its order', (t) async {
    await _pump(t, Scaffold(body: AccountsScreen(client: _Daemon())));
    await t.tap(find.text('Work'));
    await t.pumpAndSettle();
    expect(find.text('Work, primary'), findsOneWidget);
    expect(find.text('Already first'), findsOneWidget);
  });

  testWidgets('Back returns to the previous folder before closing', (t) async {
    await _pump(
        t,
        Scaffold(
            body: Builder(
                builder: (c) => TextButton(
                    onPressed: () =>
                        showFolderBrowserSheet(c, client: _Daemon()),
                    child: const Text('open')))));
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    await t.tap(find.text('code'));
    await t.pumpAndSettle();
    expect(find.text('Select code'), findsOneWidget);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(find.text('Select me'), findsOneWidget);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(find.text('Choose folder'), findsNothing);
  });

  testWidgets('a model that did not load is not named', (t) async {
    await _pump(
        t,
        NewSessionDraft(
          client: _Daemon()..configFails = true,
          machineLabel: 'Studio',
          folder: '/home/me/code',
          layout: NewSessionLayout.phone,
          onStart: (_, __, ___, ____) async {},
        ));
    expect(find.text('Not loaded, tap to retry'), findsOneWidget);
    expect(find.text('Studio · ~/code'), findsOneWidget);
  });

  testWidgets('switcher rows can be activated by a screen reader', (t) async {
    final semantics = t.ensureSemantics();
    await _pump(
        t,
        Scaffold(
            body: EveryoneSwitcher(
          agents: const [],
          groups: const [],
          sessions: [
            SessionInfo.fromJson({'id': 's', 'title': 'Fix login'})
          ],
          onOpenAgent: (_) {},
          onOpenGroup: (_) {},
          onOpenSession: (_) {},
        )));
    final node = t.getSemantics(find.bySemanticsLabel('Fix login'));
    expect(node.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
    semantics.dispose();
  });

  testWidgets('Pin is a named action on the agent row', (t) async {
    final semantics = t.ensureSemantics();
    Pins.instance.clear();
    final agent =
        CoordinationAgent.fromJson({'id': 'ana', 'display_name': 'ana'});
    await _pump(
        t,
        Scaffold(
            body: Builder(
                builder: (c) => agentPinSemantics(c, agent,
                    host: 'h',
                    child: const ListTile(title: Text('ana row'))))));
    final data =
        t.getSemantics(find.bySemanticsLabel('ana row')).getSemanticsData();
    expect(
        data.customSemanticsActionIds!
            .map((id) => CustomSemanticsAction.getAction(id)!.label),
        ['Pin']);
    semantics.dispose();
  });
}
