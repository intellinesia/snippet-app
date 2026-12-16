import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:snippet/api.dart';
import 'package:snippet/chat/chat_style.dart';
import 'package:snippet/chat/group_post.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/agent_card.dart';
import 'package:snippet/screens/desktop_home.dart';
import 'package:snippet/screens/shell_card_tab_strip.dart';
import 'package:snippet/screens/shell_models.dart';
import 'package:snippet/screens/wake_rows.dart';
import 'package:snippet/swr.dart';
import 'package:snippet/theme.dart';
import 'package:snippet/wake_models.dart';

class _Client extends DaemonClient {
  _Client() : super('https://daemon.invalid', 'test-token');

  final _events = DeviceEventHub.local();

  @override
  DeviceEventHub get deviceEvents => _events;

  @override
  Future<List<CoordinationAgent>> coordinationAgents() async => [
        CoordinationAgent.fromJson({
          'id': 'builder',
          'display_name': 'Builder',
          'handle': 'builder',
        })
      ];

  @override
  Future<List<GroupSummary>> groups() async => const [];
}

Future<void> _desktop(Future<void> Function() body) async {
  debugDefaultTargetPlatformOverride = TargetPlatform.linux;
  try {
    await body();
  } finally {
    debugDefaultTargetPlatformOverride = null;
  }
}

Widget _scaled(Widget child, double scale, {double width = 700}) => MaterialApp(
      theme: buildAppTheme(),
      home: MediaQuery(
        data: MediaQueryData(
          size: Size(width, 800),
          textScaler: TextScaler.linear(scale),
        ),
        child: Scaffold(body: Center(child: child)),
      ),
    );

void main() {
  testWidgets('B1 desktop sidebar row height grows at 200% text', (t) async {
    await _desktop(() async {
      Widget row() => SizedBox(
            width: 280,
            child: AgentRowShell(
              avatar: const SizedBox.expand(),
              name: 'Builder',
              preview: 'Running the desktop audit',
              time: '09:30',
              onTap: () {},
            ),
          );

      await t.pumpWidget(_scaled(row(), 1));
      final normal = t.getSize(find.byType(AgentRowShell)).height;
      await t.pumpWidget(_scaled(row(), 2));
      final large = t.getSize(find.byType(AgentRowShell)).height;

      expect(normal, greaterThanOrEqualTo(44));
      expect(large, greaterThan(normal * 1.5));
      expect(t.takeException(), isNull);
    });
  });

  testWidgets('B2 Home rows do not overflow at 200% text', (t) async {
    await _desktop(() async {
      final session = SessionInfo.fromJson({
        'id': 's1',
        'title': 'Desktop audit',
        'agent_id': 'builder',
        'status': 'running',
        'running': true,
      });
      await t.pumpWidget(_scaled(
        SizedBox(
          width: 700,
          height: 800,
          child: DesktopHome(
            client: _Client(),
            sessions: [session],
            onOpenSession: (_) {},
            onOpenAgent: (_) {},
            onRefresh: () {},
            onOpenAllSessions: () {},
          ),
        ),
        2,
      ));
      await t.pump();
      await t.pump();

      expect(find.text('Builder'), findsWidgets);
      expect(t.takeException(), isNull);
    });
  });

  testWidgets('B3 wide wakes table switches to scalable rows at 200% text',
      (t) async {
    await _desktop(() async {
      const entry = WakeEntry(
        type: WakeType.every,
        id: 'w1',
        owner: 'builder',
        ownerKind: 'agent',
        title: 'Check desktop audit',
        detail: 'every morning',
        status: WakeStatus.pending,
        nextAt: 1790000000,
      );
      await t.pumpWidget(_scaled(
        SizedBox(
          width: 900,
          height: 500,
          child: WakeDeskTable(
            entries: const [entry],
            ownerName: (_) => 'Builder',
            actions: const WakeRowActions(),
            now: DateTime(2026, 1, 1),
          ),
        ),
        2,
      ));
      await t.pump();

      expect(find.byType(WakePhoneRow), findsOneWidget);
      expect(find.text('Check desktop audit'), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  });

  testWidgets('m10 desktop sender header grows at 200% text', (t) async {
    await _desktop(() async {
      Widget header() => const SizedBox(
            width: 500,
            child: GroupPostHeader(
              agentId: 'builder',
              name: 'Builder',
              time: '09:30',
            ),
          );

      await t.pumpWidget(_scaled(header(), 1));
      final normal = t.getSize(find.byType(GroupPostHeader)).height;
      await t.pumpWidget(_scaled(header(), 2));
      final large = t.getSize(find.byType(GroupPostHeader)).height;

      expect(large, greaterThan(normal));
      expect(t.takeException(), isNull);
    });
  });

  testWidgets('M4 desktop sent bubble uses a distinct tonal step', (t) async {
    await _desktop(() async {
      Color? fill;
      await t.pumpWidget(_scaled(
        ChatBubble(
          mine: true,
          child: Builder(builder: (context) {
            fill = ChatBubbleFill.of(context);
            return const Text('hello');
          }),
        ),
        1,
      ));

      expect(fill, AppColors.surface3);
      expect(fill, isNot(AppColors.surface2));
    });
  });

  testWidgets('m1 narrow tab strip compresses cards before clipping labels',
      (t) async {
    await _desktop(() async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(700, 500);
      addTearDown(t.view.reset);
      final client = _Client();
      final tabs = [
        for (var i = 0; i < 3; i++)
          ShellTab.session(
            client: client,
            instanceUrl: 'https://daemon.invalid',
            sessionId: 's$i',
            title: 'Desktop audit session $i',
          ),
      ];
      await t.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        home: Scaffold(
          body: CardTabStrip(
            controller: ScrollController(),
            tabs: tabs,
            activeIndex: 0,
            onMenu: () {},
            subtitleForTab: (_) => 'session',
            canCloseTab: (_) => true,
            onActivateTab: (_) {},
            onTabMenu: (_) {},
            onCloseTab: (_) {},
            onNewTab: () {},
            chipKeyFor: (key) => GlobalKey(),
          ),
        ),
      ));
      await t.pump();

      final width = t.getSize(find.byType(CardTabChip).first).width;
      expect(width, lessThan(220));
      expect(width, greaterThanOrEqualTo(148));
      expect(t.takeException(), isNull);
    });
  });
}
