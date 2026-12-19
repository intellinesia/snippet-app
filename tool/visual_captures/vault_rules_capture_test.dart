// Opt-in screenshots of production widgets against fictional rule data.
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/api.dart';
import 'package:snippet/desktop_layout.dart';
import 'package:snippet/screens/vault.dart';
import 'package:snippet/theme.dart';
import 'package:snippet/vault_rules.dart';

class _Example extends DaemonClient {
  _Example() : super('http://localhost:1', 'test');
  @override
  Future<ClassifierSettingsStatus?> classifierSettings() async =>
      const ClassifierSettingsStatus(jevKeySet: true, geminiKeySet: false);

  @override
  Future<List<String>> vaultList() async => [
        'STAGING_DEPLOY_TOKEN',
        'PROD_DEPLOY_TOKEN',
      ];
  @override
  Future<VaultRuleDocument?> vaultRules(String name) async => VaultRuleDocument(
        name,
        'v1',
        [
          'Only the Release desk may deploy to staging.',
          'Always ask me before a production deploy.',
        ],
        ['local', 'jev', 'google'],
      );
}

void main() {
  final dir = Platform.environment['SHOT_DIR'];
  if (dir == null) return;
  for (final mobile in [false, true]) {
    testWidgets('capture the Vault rules on ${mobile ? "phone" : "desktop"}', (
      t,
    ) async {
      final size = mobile ? const Size(390, 810) : const Size(780, 720);
      debugDefaultTargetPlatformOverride =
          mobile ? TargetPlatform.android : TargetPlatform.macOS;
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = size;
      try {
        await t.pumpWidget(
          RepaintBoundary(
            key: const ValueKey('shot'),
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: buildAppTheme(),
              home: Scaffold(
                backgroundColor: AppColors.bg,
                body: VaultScreen(client: _Example(), embedded: !mobile),
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
        await t.tap(find.text('STAGING_DEPLOY_TOKEN').first);
        await t.pumpAndSettle();
        expect(
          find.text('Only the Release desk may deploy to staging.'),
          findsOneWidget,
        );
        Future<void> capture(String name) async {
          await t.runAsync(() async {
            final b = t.renderObject<RenderRepaintBoundary>(
              find.byKey(const ValueKey('shot')),
            );
            final image = await b.toImage(pixelRatio: 2);
            final bytes = await image.toByteData(
              format: ui.ImageByteFormat.png,
            );
            File(
              '$dir/$name.png',
            ).writeAsBytesSync(bytes!.buffer.asUint8List());
            image.dispose();
          });
        }

        await capture(mobile ? 'phone-rules' : 'desktop-vault');
        await t.tap(find.text('Only the Release desk may deploy to staging.'));
        await t.pumpAndSettle();
        expect(find.byType(EditableText), findsOneWidget);
        if (mobile) {
          expect(find.byType(SettingsHeader), findsOneWidget);
          expect(find.byTooltip('Back'), findsOneWidget);
        }
        await capture(mobile ? 'phone-edit-rule' : 'desktop-edit-rule');
        if (mobile) {
          await t.tap(find.byTooltip('Back'));
          await t.pumpAndSettle();
          expect(find.text('Approval rules'), findsOneWidget);
          await t.tap(find.text('Preview a request'));
          await t.pumpAndSettle();
          expect(find.text('Preview request'), findsOneWidget);
          await capture('phone-preview-rule');
          await t.tap(find.text('Classifier settings'));
          await t.pumpAndSettle();
          expect(find.text('Classifiers'), findsOneWidget);
          await capture('phone-classifier-settings');
          await t.tap(find.byTooltip('Back'));
          await t.pumpAndSettle();
          expect(find.text('Approval rules'), findsOneWidget);
          await t.tap(find.text('Preview a request'));
          await t.pumpAndSettle();
          await t.tap(find.byTooltip('Back'));
          await t.pumpAndSettle();
          await t.tap(find.byTooltip('Back'));
          await t.pumpAndSettle();
          expect(find.text('STAGING_DEPLOY_TOKEN'), findsOneWidget);
          expect(find.text('Approval rules'), findsNothing);
        }
      } finally {
        debugDefaultTargetPlatformOverride = null;
        t.view.reset();
      }
    });
  }
}
