import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:snippet/api.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/new_session_draft.dart';
import 'package:snippet/theme.dart';

class _FakeDaemon extends DaemonClient {
  _FakeDaemon() : super('https://daemon.invalid', 'test-token');

  List<SessionInfo> sessionList = const [];
  int sessionsCalls = 0;
  bool configFails = false;
  String active = 'opus';

  @override
  Future<ServerConfig> getConfig({bool force = false}) async {
    if (configFails) throw Exception('offline');
    return ServerConfig.fromJson({
      'profiles': [
        {'name': 'opus', 'provider': 'anthropic', 'model': 'claude'},
        {'name': 'gemini-pro', 'provider': 'gemini', 'model': 'gemini'},
      ],
      'active': active,
    });
  }

  @override
  Future<RepoWorktrees> worktrees(String folder) async =>
      RepoWorktrees.fromJson({
        'repo': folder,
        'worktrees': [
          {'path': folder, 'branch': 'main'},
        ],
      });

  @override
  Future<List<SessionInfo>> sessions({String? folder, int? limit}) async {
    sessionsCalls++;
    return sessionList;
  }
}

SessionInfo _session(
  String id,
  String title, {
  int lastActive = 0,
  String? profile,
  String folder = '/repo',
  String? originFolder,
  String? branch,
  String? agentId,
}) =>
    SessionInfo.fromJson({
      'id': id,
      'folder': folder,
      'title': title,
      'status': 'idle',
      'last_active': lastActive,
      'profile': profile,
      'origin_folder': originFolder,
      'branch': branch,
      'agent_id': agentId,
    });

Future<void> _pump(
  WidgetTester tester,
  _FakeDaemon client, {
  SessionInfo? source,
  List<SessionInfo>? recents,
  ValueChanged<String>? onOpen,
  String? folder = '/repo',
  NewSessionLayout layout = NewSessionLayout.sheet,
  void Function(String? profile)? onStart,
}) async {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = const Size(800, 900);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    theme: buildAppTheme(),
    home: Scaffold(
      body: NewSessionDraft(
        client: client,
        machineLabel: 'test',
        folder: folder,
        source: source,
        recentSessions: recents,
        onOpenSession: onOpen,
        layout: layout,
        onStart: (_, __, profile, ____) async => onStart?.call(profile),
      ),
    ),
  ));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('source session prefills folder and profile',
      (tester) async {
    final client = _FakeDaemon();
    final source = _session(
      'src',
      'Source session',
      folder: '/src-project',
      profile: 'gemini-pro',
      branch: 'feature-x',
    );
    await _pump(tester, client, source: source, folder: null);

    expect(find.text('src-project'), findsOneWidget);
    expect(find.text('gemini-pro'), findsOneWidget);
  });

  final desktop = TargetPlatformVariant.only(TargetPlatform.linux);

  testWidgets('a missing default still leaves the profiles to choose from',
      (tester) async {
    final client = _FakeDaemon()..active = 'gone';
    String? started;
    await _pump(tester, client,
        layout: NewSessionLayout.hero, onStart: (p) => started = p);

    await tester.tap(find.text('Choose profile'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('gemini-pro').last);
    await tester.pumpAndSettle();
    expect(find.text('Choose profile'), findsNothing);

    await tester.enterText(find.byType(TextField).first, 'hello');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(started, 'gemini-pro');
  }, variant: desktop);

  testWidgets('profiles that did not load can be retried', (tester) async {
    final client = _FakeDaemon()..configFails = true;
    await _pump(tester, client, layout: NewSessionLayout.hero);

    await tester.tap(find.text('Retry profiles'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Profiles did not load. Try again.'), findsOneWidget);
    expect(find.text('Retry profiles'), findsOneWidget);

    client.configFails = false;
    await tester.tap(find.text('Retry profiles'));
    await tester.pumpAndSettle();
    expect(find.text('Inference profile'), findsOneWidget);
    expect(find.text('gemini-pro'), findsOneWidget);
    await tester.pumpAndSettle(const Duration(seconds: 6));
  }, variant: desktop);
}
