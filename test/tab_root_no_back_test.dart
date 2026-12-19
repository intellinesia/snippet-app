import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:snippet/api.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/artifacts_screen.dart';
import 'package:snippet/theme.dart';

class _Client extends DaemonClient {
  _Client() : super('https://daemon.invalid', 'test-token');
  @override
  Future<List<Map<String, dynamic>>> getArtifactCards() async => const [
        {'id': 'd1', 'kind': 'document', 'title': 'Notes'}
      ];
  @override
  Future<List<GroupSummary>> groups() async => const [];
}

/// Artifacts on the bottom bar is a tab, so the bar is the way out and a
/// back arrow there leads nowhere. Opened as a page it keeps its back.
void main() {
  for (final plat in [TargetPlatform.android, TargetPlatform.iOS]) {
    for (final tabRoot in [true, false]) {
      testWidgets(
          'Artifacts ${tabRoot ? 'as a tab has no back' : 'as a page keeps back'} on ${plat.name}',
          (t) async {
        debugDefaultTargetPlatformOverride = plat;
        SharedPreferences.setMockInitialValues({});
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = const Size(412, 892);
        addTearDown(t.view.reset);
        final nav = GlobalKey<NavigatorState>();
        await t.pumpWidget(MaterialApp(
          navigatorKey: nav,
          theme: buildAppTheme(),
          home: const Scaffold(body: SizedBox.shrink()),
        ));
        // Pushed over another route, so the navigator could pop.
        nav.currentState!.push(MaterialPageRoute<void>(
            builder: (_) =>
                ArtifactsScreen(client: _Client(), tabRoot: tabRoot)));
        await t.pump();
        await t.pump(const Duration(milliseconds: 600));
        expect(find.text('Notes'), findsWidgets);
        expect(find.bySemanticsLabel('Back'),
            tabRoot ? findsNothing : findsOneWidget);
        debugDefaultTargetPlatformOverride = null;
      });
    }
  }
}
