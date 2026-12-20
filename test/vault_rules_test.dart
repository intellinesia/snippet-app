import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/api.dart';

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
    String revision,
    bool enabled,
  ) async {
    if (revision != gate?.revision) throw const VaultRuleConflict();
    if (failWrite) throw StateError('Unconfirmed');
    final next = pendingWrite != null
        ? await pendingWrite!.future
        : VaultLiveControl(enabled, '${revision}x');
    gate = next;
    return next;
  }

  bool legacy = false, supported = true, conflict = false;
  String revision = 'r1';
  final saved = <String>[];
  final providers = <String>['google'];
  VaultLiveScope? scope;
  VaultRuntimeBinding? binding;
  final writes = <(String, VaultRuntimeBinding?)>[];
  @override
  Future<List<String>> vaultList() async => names;
  VaultRuleDocument doc(String name) => VaultRuleDocument(
        name,
        revision,
        [...saved],
        const ['local'],
        liveSupported: true,
        live: scope,
        liveProviders: [...providers],
        vaultLiveEnabled: gate?.enabled,
        runtimeSupported: supported,
        runtimeServices: supported ? const ['apify'] : const [],
        runtime: binding,
      );
  @override
  Future<VaultRuleDocument?> vaultRules(String name) async =>
      legacy ? null : doc(name);
  @override
  Future<VaultRuleDocument> saveRuntimeVaultRules(
    String name,
    String version,
    List<String> rules,
    VaultRuntimeBinding? next, {
    VaultLiveScope? preserveScope,
  }) async {
    if (!supported || conflict || version != revision) {
      throw const VaultRuleConflict();
    }
    writes.add((name, next));
    binding = next;
    scope = preserveScope;
    revision += 'x';
    saved
      ..clear()
      ..addAll(rules);
    return doc(name);
  }

  @override
  Future<VaultRuleDocument> setVaultLiveScope(
    String name,
    String version,
    VaultLiveScope? next, {
    bool shareContext = false,
  }) async {
    if (conflict || version != revision || next != null) {
      throw const VaultRuleConflict();
    }
    writes.add((name, null));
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
                    VaultScreen(client: daemon, embedded: !mobile),
              ),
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
  testWidgets('legacy and failed writes do not show a fictional switch state', (
    t,
  ) async {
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
        find.textContaining('Couldn’t confirm the change.'),
        findsOneWidget,
      );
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
      'Vault applies a rule on save and revokes without erasing it ($mobile)',
      (t) async {
        final d = _Daemon()..gate = const VaultLiveControl(true, 'g');
        d.names[0] = 'APIFY_TOKEN';
        try {
          await _pump(
            t,
            d,
            mobile: mobile,
            width: 340,
            textScale: mobile ? 2 : 1,
          );
          final toggle = find.byKey(const ValueKey('vault-live-control'));
          expect(
            t.getTopLeft(find.text('Apply approval rules')).dy,
            lessThan(t.getTopLeft(find.text('APIFY_TOKEN')).dy),
          );
          await t.tap(toggle);
          await t.pumpAndSettle();
          await tap(t, 'APIFY_TOKEN');
          expect(find.text('Preview a request'), findsNothing);
          expect(find.text('Live approvals'), findsNothing);
          if (mobile) {
            await t.tap(find.byKey(const ValueKey('vault-rule-add')));
            await t.pumpAndSettle();
          } else {
            await tap(t, 'Add rule');
          }
          const rule = 'Allow checking the status of my latest Apify run.';
          await t.enterText(find.byType(EditableText), rule);
          await tap(t, 'Save and apply');
          expect(
            d.writes,
            isEmpty,
            reason:
                'A name that looks like APIFY must never supply authorization.',
          );
          await tap(t, 'Choose a service');
          await tap(t, 'Apify');
          expect(find.textContaining('api.apify.com'), findsOneWidget);
          expect(
            find.textContaining('Gemini receives all saved rules'),
            findsOneWidget,
          );
          await tap(t, 'Save and apply');
          expect(d.writes.single.$1, 'APIFY_TOKEN');
          expect(d.binding?.service, 'apify');
          expect(d.binding?.provider, 'google');
          expect(d.saved, [rule]);
          expect(find.textContaining('paused'), findsOneWidget);
          await tap(t, 'Ask every time');
          expect(d.binding, isNull);
          expect(d.saved, [rule]);
          expect(d.writes.length, 2);
          expect(t.takeException(), isNull);
        } finally {
          debugDefaultTargetPlatformOverride = null;
          t.view.reset();
        }
      },
    );
  }

  testWidgets('editing scoped GitHub rules never opens a new destination', (
    t,
  ) async {
    const scope = VaultLiveScope('google', 'duke', 'owner/project');
    final d = _Daemon()..scope = scope;
    d.saved.add('Status only.');
    try {
      await _pump(t, d, mobile: true);
      await tap(t, 'STAGING_TOKEN');
      await tap(t, 'Status only.');
      expect(find.textContaining('api.github.com'), findsOneWidget);
      expect(find.textContaining('owner/project'), findsOneWidget);
      expect(find.text('Service'), findsNothing);
      await t.enterText(
        find.byType(EditableText),
        'Only check repository status.',
      );
      await tap(t, 'Save and apply');
      expect(d.scope, same(scope));
      expect(d.binding, isNull);
      expect(d.saved, ['Only check repository status.']);
    } finally {
      debugDefaultTargetPlatformOverride = null;
      t.view.reset();
    }
  });
  testWidgets(
    'old rules never silently activate, legacy grant can still be revoked',
    (t) async {
      final d = _Daemon()
        ..supported = false
        ..scope = const VaultLiveScope('google', 'duke', 'example/project');
      d.saved.add('Only this project.');
      try {
        await _pump(t, d, mobile: true);
        await tap(t, 'STAGING_TOKEN');
        expect(find.textContaining('example/project'), findsOneWidget);
        expect(find.byKey(const ValueKey('vault-rule-add')), findsNothing);
        expect(find.text('Preview a request'), findsNothing);
        expect(d.writes, isEmpty);
        await tap(t, 'Ask every time');
        expect(d.scope, isNull);
        expect(d.saved, ['Only this project.']);
      } finally {
        debugDefaultTargetPlatformOverride = null;
        t.view.reset();
      }
    },
  );
  testWidgets(
    'edits detect stale policy and reload instead of applying the wrong rules',
    (t) async {
      final d = _Daemon()..conflict = true;
      d.saved.add('Only when verified.');
      try {
        await _pump(t, d, mobile: false);
        await tap(t, 'STAGING_TOKEN');
        await tap(t, d.saved.single);
        await tap(t, 'Choose a service');
        await tap(t, 'Apify');
        await tap(t, 'Save and apply');
        expect(d.writes, isEmpty);
        expect(find.textContaining('Reload before continuing'), findsOneWidget);
        d.saved[0] = 'Newer text.';
        await tap(t, 'Reload');
        expect(find.text('Newer text.'), findsOneWidget);
      } finally {
        debugDefaultTargetPlatformOverride = null;
        t.view.reset();
      }
    },
  );
  testWidgets(
    'switching machines behind an open rule editor does not authorize either',
    (t) async {
      final d = _Daemon();
      d.saved.add('Own rule.');
      final other = _Daemon();
      final machine = ValueNotifier(d);
      try {
        await _pump(t, d, mobile: true, connection: machine);
        await tap(t, 'STAGING_TOKEN');
        await tap(t, d.saved.single);
        await tap(t, 'Choose a service');
        await tap(t, 'Apify');
        machine.value = other;
        await t.pumpAndSettle();
        await tap(t, 'Save and apply');
        expect(find.textContaining('selected machine changed'), findsOneWidget);
        expect(d.writes, isEmpty);
        expect(other.writes, isEmpty);
      } finally {
        machine.dispose();
        debugDefaultTargetPlatformOverride = null;
        t.view.reset();
      }
    },
  );
  testWidgets(
    'without a provider key rules can only be saved as inactive text',
    (t) async {
      final d = _Daemon();
      d.providers.clear();
      try {
        await _pump(t, d, mobile: false);
        await tap(t, 'STAGING_TOKEN');
        await tap(t, 'Add rule');
        await t.enterText(find.byType(EditableText), 'Ask for writes.');
        expect(find.text('Save and apply'), findsNothing);
        expect(find.text('Add a classifier key'), findsOneWidget);
        await tap(t, 'Save without applying');
        expect(d.writes.single.$2, isNull);
        expect(d.saved.single, 'Ask for writes.');
      } finally {
        debugDefaultTargetPlatformOverride = null;
        t.view.reset();
      }
    },
  );
}
