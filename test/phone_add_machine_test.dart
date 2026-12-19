import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/api.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/add_instance.dart';
import 'package:snippet/screens/settings_panel.dart';
import 'package:snippet/theme.dart';

class _Client extends DaemonClient {
  _Client() : super('http://127.0.0.1:1', 'tok');

  @override
  Future<bool> health({Duration timeout = const Duration(seconds: 2)}) async =>
      false;

  @override
  Future<ServerConfig> getConfig({bool force = false}) async =>
      ServerConfig.fromJson({'manual_approval': false});
}

void main() {
  // The phone Machines page had no way to add a machine.
  for (final saved in [0, 1]) {
    testWidgets('phone Machines adds a machine from the header with $saved saved',
        (t) async {
      SharedPreferences.setMockInitialValues({});
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(393, 852);
      addTearDown(t.view.reset);
      const inst =
          Instance(name: 'personal', url: 'http://127.0.0.1:8787', token: 't');
      final key = GlobalKey<SettingsSectionViewState>();
      await t.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        home: Scaffold(
          body: SettingsSectionView(
            key: key,
            client: _Client(),
            instances: saved == 0 ? const [] : const [inst],
            active: saved == 0 ? null : inst,
            page: SettingsPage.general,
            chromeless: true,
            onRemove: (_) {},
          ),
        ),
      ));
      await t.pumpAndSettle();
      // The add lives in the Settings header's plus, not a row.
      expect(find.byKey(const ValueKey('add-machine')), findsNothing);
      expect(settingsAddLabel(SettingsPage.general), 'Add machine');
      key.currentState!.triggerCreate(SettingsPage.general);
      await t.pumpAndSettle();
      expect(find.byType(AddInstanceScreen), findsOneWidget);
      debugDefaultTargetPlatformOverride = null;
    });
  }
}
