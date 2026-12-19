import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/api.dart';
import 'package:snippet/desktop_layout.dart';
import 'package:snippet/widgets.dart';
import 'package:snippet/screens/vault.dart';
import 'package:snippet/theme.dart';
import 'package:snippet/settings_form.dart';
import 'package:snippet/vault_rules.dart';

class _Daemon extends DaemonClient {
  _Daemon() : super('http://127.0.0.1:1', 'unused');
  final names = ['STAGING_TOKEN', 'PRODUCTION_TOKEN'];
  bool legacy = false, conflict = false;
  final saved = <String>[];
  final writes = <String>[];
  final checks = <(String, String, bool)>[];
  @override
  Future<List<String>> vaultList() async => names;
  @override
  Future<VaultRuleDocument?> vaultRules(String name) async => legacy
      ? null
      : VaultRuleDocument(name, 'r1', [...saved], ['local', 'jev', 'google']);
  @override
  Future<VaultRuleDocument> saveVaultRules(
    String name,
    String revision,
    List<String> rules,
  ) async {
    if (conflict) throw const VaultRuleConflict();
    writes.add(name);
    saved
      ..clear()
      ..addAll(rules);
    return VaultRuleDocument(
      name,
      'r2',
      [...rules],
      ['local', 'jev', 'google'],
    );
  }

  @override
  Future<VaultRulePreview> previewVaultRules(
    String name,
    String revision,
    String intent,
    String provider, {
    bool shareRuleText = false,
  }) async {
    checks.add((intent, provider, shareRuleText));
    return const VaultRulePreview(false, 'The sample does not match.');
  }
}

Future<void> _pump(WidgetTester t, _Daemon c,
    {required bool mobile, double textScale = 1, double width = 320}) async {
  debugDefaultTargetPlatformOverride =
      mobile ? TargetPlatform.android : TargetPlatform.linux;
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = mobile ? Size(width, 740) : const Size(850, 900);
  await t.pumpWidget(
    MaterialApp(
      theme: buildAppTheme(),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: Scaffold(
        body: VaultScreen(client: c, embedded: !mobile),
      ),
    ),
  );
  await t.pumpAndSettle();
}

Future<void> tap(WidgetTester t, String text) async {
  final finder = find.text(text).last;
  await t.ensureVisible(finder);
  await t.tap(finder);
  await t.pumpAndSettle();
}

void main() {
  for (final mobile in [true, false]) {
    testWidgets(
      'author and preview natural language on the selected secret (${mobile ? "phone" : "desktop"})',
      (t) async {
        final c = _Daemon();
        try {
          await _pump(t, c, mobile: mobile);
          await tap(t, 'STAGING_TOKEN');
          await tap(t, 'Add rule');
          const words =
              'Ask me before every production change. Staging reads are fine.';
          await t.enterText(find.byType(EditableText), words);
          await tap(t, 'Save rule');
          expect(c.writes, ['STAGING_TOKEN']);
          expect(c.saved, [words]);
          expect(find.text(words), findsOneWidget);
          await tap(t, 'Preview a request');
          await tap(t, 'Run preview');
          expect(c.checks, [('read_status', 'local', false)]);
          expect(find.text('Would ask'), findsOneWidget);
          expect(find.text('Allow once'), findsNothing);
          expect(
            find.text('This was a preview. No secret was used.'),
            findsOneWidget,
          );
          expect(t.takeException(), isNull);
        } finally {
          debugDefaultTargetPlatformOverride = null;
          t.view.reset();
        }
      },
    );
  }

  testWidgets(
      '340dp phone at double text scale preserves the Vault gutter and every edit action',
      (t) async {
    final c = _Daemon()
      ..saved.add(
          'Ask before publishing a production release. Read the staging status first.');
    try {
      await _pump(t, c, mobile: true, width: 340, textScale: 2);
      await tap(t, 'STAGING_TOKEN');
      final group = t.getRect(find.byKey(const ValueKey('vault-rule-inset')));
      expect(group.left, closeTo(S.s16, 0.01));
      expect(340 - group.right, closeTo(S.s16, 0.01));
      expect(find.byType(SettingsHeader), findsOneWidget);
      expect(find.byTooltip('Back'), findsOneWidget);
      await tap(t, c.saved.single);
      expect(find.byType(SettingsHeader), findsOneWidget);
      expect(find.text('Edit rule'), findsOneWidget);
      expect(
        find.ancestor(
            of: find.byType(AppField), matching: find.byType(GroupedTiles)),
        findsNothing,
      );
      for (final text in ['Remove rule', 'Cancel', 'Save rule']) {
        final f = find.text(text);
        await t.ensureVisible(f);
        final r = t.getRect(f);
        expect(r.left, greaterThanOrEqualTo(S.s16));
        expect(r.right, lessThanOrEqualTo(340 - S.s16));
      }
      await t.tap(find.byTooltip('Back'));
      await t.pumpAndSettle();
      expect(find.text('Approval rules'), findsOneWidget);
      await tap(t, 'Preview a request');
      expect(find.byType(SettingsHeader), findsOneWidget);
      await tap(t, 'Run preview');
      expect(find.text('Would ask'), findsOneWidget);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(find.text('Approval rules'), findsOneWidget);
      await t.tap(find.byTooltip('Back'));
      await t.pumpAndSettle();
      expect(find.text('STAGING_TOKEN'), findsOneWidget);
      expect(find.text('Approval rules'), findsNothing);
      expect(t.takeException(), isNull);
    } finally {
      debugDefaultTargetPlatformOverride = null;
      t.view.reset();
    }
  });

  testWidgets('old daemon keeps Vault and presents no writes or previews', (
    t,
  ) async {
    final c = _Daemon()..legacy = true;
    try {
      await _pump(t, c, mobile: true);
      await tap(t, 'PRODUCTION_TOKEN');
      expect(find.text('Approval rules unavailable'), findsOneWidget);
      expect(find.text('Save rule'), findsNothing);
      expect(find.text('Run preview'), findsNothing);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(find.text('STAGING_TOKEN'), findsOneWidget);
      expect(find.text('Remove'), findsNWidgets(2));
      expect(c.writes, isEmpty);
      expect(c.checks, isEmpty);
    } finally {
      debugDefaultTargetPlatformOverride = null;
      t.view.reset();
    }
  });

  testWidgets(
    'stale revision never overwrites rules already changed elsewhere',
    (t) async {
      final c = _Daemon()..conflict = true;
      try {
        await _pump(t, c, mobile: false);
        await tap(t, 'STAGING_TOKEN');
        await tap(t, 'Add rule');
        await t.enterText(find.byType(EditableText), 'Ask me first.');
        await tap(t, 'Save rule');
        expect(
          find.text('These rules changed. Reload before continuing.'),
          findsOneWidget,
        );
        expect(c.writes, isEmpty);
        c.saved.add('Newer rule from another device.');
        await tap(t, 'Reload');
        expect(find.text(c.saved.single), findsOneWidget);
      } finally {
        debugDefaultTargetPlatformOverride = null;
        t.view.reset();
      }
    },
  );

  testWidgets('remote preview requires consent for every individual request', (
    t,
  ) async {
    final c = _Daemon()
      ..saved.add('Deploy to staging when the release is tagged.');
    try {
      await _pump(t, c, mobile: false);
      await tap(t, 'STAGING_TOKEN');
      await tap(t, 'Preview a request');
      await tap(t, 'Local match');
      await tap(t, 'Google');
      await tap(t, 'Run preview');
      expect(c.checks, isEmpty);
      // Both the popup and the settings switch use the native settings kit.
      final sw = find.byType(SettingsSwitch);
      await t.ensureVisible(sw);
      await t.tap(sw);
      await t.pumpAndSettle();
      await tap(t, 'Run preview');
      expect(c.checks, [('read_status', 'google', true)]);
      await tap(t, 'Run preview');
      expect(c.checks, hasLength(1));
    } finally {
      debugDefaultTargetPlatformOverride = null;
      t.view.reset();
    }
  });
}
