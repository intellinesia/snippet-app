import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:snippet/chat/agent_panel_body.dart';
import 'package:snippet/models.dart';

import 'support/wake_fakes.dart';

class _Client extends FakeWakeClient {
  @override
  Future<List<TaskItem>> tasks({
    String? status,
    String? agentId,
    int? limit,
  }) async =>
      const [];
}

const _prose = 'Hi boss, the consolidated desktop pass is provisional.';
const _detail = 'Reviewing the settings dialog spec';

CoordinationAgent _agent({required bool active}) => CoordinationAgent.fromJson({
      'id': 'mobile-ui-design',
      'display_name': 'Mobile UI Design',
      'last_message': {
        'text': _prose,
        'at': DateTime.now()
            .subtract(const Duration(hours: 3))
            .toUtc()
            .toIso8601String(),
      },
      'presence': active
          ? {
              'state': 'working',
              'detail': _detail,
              'since': DateTime.now()
                  .subtract(const Duration(minutes: 4))
                  .toUtc()
                  .toIso8601String(),
            }
          : {'state': 'idle'},
    });

Future<void> _pump(WidgetTester t, {required bool active}) async {
  SharedPreferences.setMockInitialValues({});
  t.view.physicalSize = const Size(400, 1400);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(
    home: Scaffold(
      body: SingleChildScrollView(
        child: AgentPanelBody(
          client: _Client(),
          agentId: 'mobile-ui-design',
          name: 'Mobile UI Design',
          sub: 'mobile-ui-design · swe-2.1',
          agent: _agent(active: active),
          onInbox: () {},
          onBoard: () {},
          onMemory: () {},
          onTasks: () {},
          settings: [AgentSettingRow('activity', 'Automated wakes', '', () {})],
        ),
      ),
    ),
  ));
  await t.pumpAndSettle();
}

void main() {
  for (final mobile in [false, true]) {
    final where = mobile ? 'mobile' : 'desktop';

    testWidgets('$where quiet panel shows no last-message card', (t) async {
      debugDefaultTargetPlatformOverride =
          mobile ? TargetPlatform.android : TargetPlatform.macOS;
      await _pump(t, active: false);
      expect(find.text('Last message'), findsNothing);
      expect(find.textContaining('consolidated desktop'), findsNothing);
      expect(find.text('Nothing on its desk.'), findsNothing);
      // Desktop says Quiet in its status line; mobile in the subtitle.
      expect(
          find.text(mobile
              ? 'Quiet \u00b7 mobile-ui-design \u00b7 swe-2.1'
              : 'Quiet'),
          findsOneWidget);
      expect(t.takeException(), isNull);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('$where active panel keeps the presence card', (t) async {
      debugDefaultTargetPlatformOverride =
          mobile ? TargetPlatform.android : TargetPlatform.macOS;
      await _pump(t, active: true);
      expect(find.text(_detail), findsOneWidget);
      expect(find.textContaining('Quiet'), findsNothing);
      expect(find.textContaining('consolidated desktop'), findsNothing);
      if (mobile) {
        expect(find.text('Working'), findsOneWidget);
      } else {
        expect(find.text('Now'), findsOneWidget);
      }
      expect(t.takeException(), isNull);
      debugDefaultTargetPlatformOverride = null;
    });
  }
}
