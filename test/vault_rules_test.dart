import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/api.dart';
import 'package:snippet/models.dart';
import 'package:snippet/desktop_layout.dart';
import 'package:snippet/widgets.dart';
import 'package:snippet/screens/vault.dart';
import 'package:snippet/theme.dart';
import 'package:snippet/settings_form.dart';
import 'package:snippet/vault_rules.dart';

class _Daemon extends DaemonClient {
  _Daemon() : super('http://127.0.0.1:1', 'unused');
  final names = ['STAGING_TOKEN', 'PRODUCTION_TOKEN'];
  VaultLiveControl? gate;
  bool failWrite = false;
  Completer<VaultLiveControl>? pendingWrite;
  @override
  Future<VaultLiveControl?> vaultLiveControl() async => gate;
  @override
  Future<VaultLiveControl> setVaultLiveControl(
      String revision, bool enabled) async {
    if (revision != gate?.revision) throw const VaultRuleConflict();
    if (failWrite) throw StateError('Unconfirmed');
    final next = pendingWrite != null
        ? await pendingWrite!.future
        : VaultLiveControl(enabled, '${revision}x');
    gate = next;
    return next;
  }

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

class _LiveDaemon extends _Daemon {
  VaultLiveScope? scope;
  String revision = 'r1';
  final history = <(String, String, VaultLiveScope?, bool)>[];
  _LiveDaemon() {
    saved.add('Allow only reading whether this repository is archived.');
  }
  VaultRuleDocument doc(String name) => VaultRuleDocument(
        name,
        revision,
        [...saved],
        ['local'],
        liveSupported: true,
        vaultLiveEnabled: gate?.enabled,
        live: scope,
        liveProviders: const ['google'],
      );
  @override
  Future<VaultRuleDocument?> vaultRules(String name) async => doc(name);
  @override
  Future<List<CoordinationAgent>> coordinationAgents() async => [
        CoordinationAgent.fromJson({'id': 'duke', 'display_name': 'Duke'}),
      ];
  @override
  Future<VaultRuleDocument> setVaultLiveScope(
    String name,
    String version,
    VaultLiveScope? next, {
    bool shareContext = false,
  }) async {
    if (conflict || revision != version) throw const VaultRuleConflict();
    history.add((name, version, next, shareContext));
    scope = next;
    revision += 'x';
    return doc(name);
  }

  @override
  Future<VaultRuleDocument> saveVaultRules(
    String name,
    String version,
    List<String> rules,
  ) async {
    await super.saveVaultRules(name, version, rules);
    scope = null;
    revision += 'x';
    return doc(name);
  }
}

Future<void> _pump(
  WidgetTester t,
  _Daemon c, {
  required bool mobile,
  double textScale = 1,
  double width = 320,
  ValueNotifier<_Daemon>? connection,
}) async {
  debugDefaultTargetPlatformOverride =
      mobile ? TargetPlatform.android : TargetPlatform.linux;
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = mobile ? Size(width, 740) : const Size(850, 900);
  await t.pumpWidget(
    MaterialApp(
      theme: buildAppTheme(),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: Scaffold(
        body: connection == null
            ? VaultScreen(client: c, embedded: !mobile)
            : ValueListenableBuilder<_Daemon>(
                valueListenable: connection,
                builder: (_, daemon, __) =>
                    VaultScreen(client: daemon, embedded: !mobile)),
      ),
    ),
  );
  await t.pumpAndSettle();
}

Future<void> tap(WidgetTester t, String text) async {
  final finder = find.text(text).last;
  await Scrollable.ensureVisible(t.element(finder), alignment: 0.5);
  await t.pumpAndSettle();
  await t.tap(finder);
  await t.pumpAndSettle();
}

void main() {
  testWidgets('legacy and failed writes do not show a fictional switch state',
      (t) async {
    final c = _Daemon();
    final toggle = find.byKey(const ValueKey('vault-live-control'));
    final connection = ValueNotifier(c);
    try {
      await _pump(t, c, mobile: false, connection: connection);
      expect(toggle, findsNothing);
      expect(find.textContaining('Update this daemon'), findsOneWidget);
      expect(find.text('STAGING_TOKEN'), findsOneWidget);
      final other = _Daemon()
        ..gate = const VaultLiveControl(true, 'b')
        ..failWrite = true;
      connection.value = other;
      await t.pumpAndSettle();
      await t.tap(toggle);
      await t.pumpAndSettle();
      expect(
          find.textContaining('Couldn’t confirm the change.'), findsOneWidget);
      expect(toggle, findsNothing);
      await tap(t, 'Reload');
      expect(t.widget<SettingsSwitch>(toggle).value, isTrue);
      other.failWrite = false;
      final pending = Completer<VaultLiveControl>();
      other.pendingWrite = pending;
      await t.tap(toggle);
      await t.pump();
      connection.value = c;
      await t.pumpAndSettle();
      pending.complete(const VaultLiveControl(false, 'c'));
      await t.pumpAndSettle();
      expect(toggle, findsNothing);
      expect(find.textContaining('Update this daemon'), findsOneWidget);
    } finally {
      connection.dispose();
      debugDefaultTargetPlatformOverride = null;
      t.view.reset();
    }
  });
  for (final mobile in [true, false]) {
    testWidgets(
        'first Vault row pauses all scopes without erasing them ($mobile)',
        (t) async {
      final c = _LiveDaemon()
        ..gate = const VaultLiveControl(true, 'one')
        ..scope = const VaultLiveScope('google', 'duke', 'example/repo');
      final toggle = find.byKey(const ValueKey('vault-live-control'));
      try {
        await _pump(t, c, mobile: mobile);
        expect(t.getTopLeft(find.text('Vault live approvals')).dy,
            lessThan(t.getTopLeft(find.text('STAGING_TOKEN')).dy));
        expect(t.widget<SettingsSwitch>(toggle).value, isTrue);
        await t.tap(toggle);
        await t.pumpAndSettle();
        expect(t.widget<SettingsSwitch>(toggle).value, isFalse);
        expect(c.gate?.enabled, isFalse);
        expect(c.history, isEmpty);
        await tap(t, 'STAGING_TOKEN');
        expect(find.text('Paused'), findsOneWidget);
        expect(c.scope?.repository, 'example/repo');
      } finally {
        debugDefaultTargetPlatformOverride = null;
        t.view.reset();
      }
    });
    testWidgets(
      'author and preview natural language on the selected secret (${mobile ? "phone" : "desktop"})',
      (t) async {
        final c = _Daemon();
        try {
          await _pump(t, c, mobile: mobile);
          await tap(t, 'STAGING_TOKEN');
          if (mobile) {
            // Phone: add sits in the header.
            await t.tap(find.byKey(const ValueKey('vault-rule-add')));
            await t.pumpAndSettle();
          } else {
            await tap(t, 'Add rule');
          }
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

  for (final mobile in [true, false]) {
    testWidgets(
      'scope a real read, re-consent after edits, then revoke (${mobile ? 'phone' : 'desktop'})',
      (t) async {
        final c = _LiveDaemon();
        try {
          await _pump(
            t,
            c,
            mobile: mobile,
            width: 340,
            textScale: mobile ? 2 : 1,
          );
          await tap(t, 'STAGING_TOKEN');
          await tap(t, 'Live approvals');
          expect(find.textContaining('private or archived'), findsOneWidget);
          await tap(t, 'Choose an agent');
          await tap(t, 'Duke (duke)');
          await t.ensureVisible(find.byType(EditableText));
          await t.enterText(find.byType(EditableText), 'example/project');
          await t.pumpAndSettle();
          final sw = find.byType(SettingsSwitch);
          Future<void> consent() async {
            await Scrollable.ensureVisible(t.element(sw), alignment: 0.5);
            await t.pumpAndSettle();
            await t.tap(sw);
            await t.pumpAndSettle();
          }

          await consent();
          await t.enterText(find.byType(EditableText), 'example/changed');
          await t.pumpAndSettle();
          expect(t.widget<SettingsSwitch>(sw).value, isFalse);
          await tap(t, 'Enable live approvals');
          expect(c.history, isEmpty);
          await consent();
          await tap(t, 'Enable live approvals');
          expect(c.scope?.repository, 'example/changed');
          expect(c.scope?.agent, 'duke');
          expect(c.scope?.provider, 'google');
          expect(c.history.single.$1, 'STAGING_TOKEN');
          expect(c.history.single.$2, 'r1');
          expect(c.history.single.$4, isTrue);
          await tap(t, 'Live approvals');
          await tap(t, 'Turn off');
          expect(c.scope, isNull);
          expect(c.history.last.$4, isFalse);
          expect(c.history.last.$2, 'r1x');
          expect(
            find.text('Ask every time. Live approvals are off.'),
            mobile ? findsNothing : findsOneWidget,
          );
          expect(t.takeException(), isNull);
        } finally {
          debugDefaultTargetPlatformOverride = null;
          t.view.reset();
        }
      },
    );
  }
  testWidgets('an open phone editor cannot write after switching machines',
      (t) async {
    final original = _LiveDaemon()
      ..scope = const VaultLiveScope('google', 'duke', 'example/original');
    final other = _LiveDaemon()
      ..scope = const VaultLiveScope('google', 'duke', 'example/other');
    final connection = ValueNotifier<_Daemon>(original);
    try {
      await _pump(t, original, mobile: true, connection: connection);
      await tap(t, 'STAGING_TOKEN');
      await tap(t, 'Live approvals');
      connection.value = other;
      await t.pumpAndSettle();
      await tap(t, 'Turn off');
      expect(find.textContaining('selected machine changed'), findsOneWidget);
      expect(original.history, isEmpty);
      expect(other.history, isEmpty);
      expect(original.scope?.repository, 'example/original');
      expect(other.scope?.repository, 'example/other');
    } finally {
      debugDefaultTargetPlatformOverride = null;
      t.view.reset();
      connection.dispose();
    }
  });

  testWidgets('a pending live change never overrides a newer scope', (t) async {
    final c = _LiveDaemon()
      ..scope = const VaultLiveScope('google', 'duke', 'example/project')
      ..conflict = true;
    try {
      await _pump(t, c, mobile: true);
      await tap(t, 'STAGING_TOKEN');
      await tap(t, 'Live approvals');
      await tap(t, 'Turn off');
      expect(c.history, isEmpty);
      expect(
        find.text('These rules changed. Reload before continuing.'),
        findsOneWidget,
      );
      await tap(t, 'Reload');
      expect(find.text('example/project'), findsOneWidget);
    } finally {
      debugDefaultTargetPlatformOverride = null;
      t.view.reset();
    }
  });
  testWidgets(
      '340dp phone at double text scale preserves the Vault gutter and every edit action',
      (t) async {
    final c = _Daemon()
      ..saved.add(
          'Ask before publishing a production release. Read the staging status first.');
    try {
      await _pump(t, c, mobile: true, width: 340, textScale: 2);
      await tap(t, 'STAGING_TOKEN');
      final group = t.getRect(find.byType(SettingsGroup).first);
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
