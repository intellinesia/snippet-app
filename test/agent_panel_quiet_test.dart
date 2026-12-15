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

CoordinationAgent _agent({String state = 'idle'}) =>
    CoordinationAgent.fromJson({
      'id': 'mobile-ui-design',
      'display_name': 'Mobile UI Design',
      'last_message': {
        'text': _prose,
        'at': DateTime.now()
            .subtract(const Duration(hours: 3))
            .toUtc()
            .toIso8601String(),
      },
      'presence': state == 'idle'
          ? {'state': 'idle'}
          : {
              'state': state,
              'detail': _detail,
              'since': DateTime.now()
                  .subtract(const Duration(minutes: 4))
                  .toUtc()
                  .toIso8601String(),
            },
    });

Future<void> _pump(WidgetTester t, {String state = 'idle'}) async {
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
          agent: _agent(state: state),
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

    testWidgets('$where panel never presents quiet or working presence',
        (t) async {
      debugDefaultTargetPlatformOverride =
          mobile ? TargetPlatform.android : TargetPlatform.macOS;
      await _pump(t, state: 'working');
      expect(find.text('Last message'), findsNothing);
      expect(find.textContaining('consolidated desktop'), findsNothing);
      expect(find.text('Nothing on its desk.'), findsNothing);
      expect(find.textContaining('Quiet'), findsNothing);
      expect(find.text(_detail), findsNothing);
      expect(find.text('Working'), findsNothing);
      expect(find.text('Now'), findsNothing);
      expect(t.takeException(), isNull);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('$where waiting presence stays visible as an actionable state',
        (t) async {
      debugDefaultTargetPlatformOverride =
          mobile ? TargetPlatform.android : TargetPlatform.macOS;
      await _pump(t, state: 'waiting');
      expect(find.text(_detail), findsOneWidget);
      expect(find.textContaining('Quiet'), findsNothing);
      if (mobile) {
        expect(find.text('Waiting'), findsOneWidget);
      } else {
        expect(find.text('Now'), findsOneWidget);
      }
      expect(t.takeException(), isNull);
      debugDefaultTargetPlatformOverride = null;
    });
  }
}
