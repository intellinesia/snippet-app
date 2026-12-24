import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/api.dart';
import 'package:snippet/desktop_layout.dart';
import 'package:snippet/screens/vault.dart';
import 'package:snippet/settings_form.dart';
import 'package:snippet/theme.dart';
import 'package:snippet/vault_rules.dart';
import 'package:snippet/widgets.dart';

class _Daemon extends DaemonClient {
  _Daemon() : super('http://127.0.0.1:1', 'unused');

  final names = ['STAGING_TOKEN', 'PRODUCTION_TOKEN'];
  VaultLiveControl? gate;
  bool failWrite = false;
  Completer<VaultLiveControl>? pendingWrite;

  bool missing = false, policySupported = true, conflict = false;
  String revision = 'r1';
  final saved = <String>[];
  final writes = <(String, String, VaultRuleEvaluation?, bool)>[];
  final legacyRevokes = <String>[];
  List<String> providers = ['google'];
  VaultRuleEvaluation? evaluation;
  VaultLiveScope? legacy;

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

  VaultRuleDocument _doc(String name) => VaultRuleDocument(
        name,
        revision,
        [...saved],
        policySupported: policySupported,
        vaultLiveEnabled: gate?.enabled,
        liveProviders: providers,
        evaluation: evaluation,
        live: legacy,
      );

  @override
  Future<List<String>> vaultList() async => names;

  @override
  Future<VaultRuleDocument?> vaultRules(String name) async =>
      missing ? null : _doc(name);

  @override
  Future<VaultRuleDocument> saveVaultPolicy(
    String name,
    String version,
    List<String> rules,
    VaultRuleEvaluation? next, {
    bool shareContext = false,
  }) async {
    if (conflict || revision != version) throw const VaultRuleConflict();
    if (!policySupported || (legacy != null && next != null)) {
      fail('the editor tried to grant authority through a legacy path');
    }
    writes.add((name, version, next, shareContext));
    saved
      ..clear()
      ..addAll(rules);
    revision += 'x';
    evaluation = next;
    legacy = null;
    return _doc(name);
  }

  @override
  Future<VaultRuleDocument> revokeLegacyVaultScope(
      String name, String version) async {
    if (conflict || revision != version) throw const VaultRuleConflict();
    legacyRevokes.add(name);
    legacy = null;
    revision += 'x';
    return _doc(name);
  }

  @override
  Future<ClassifierSettingsStatus?> classifierSettings() async =>
      ClassifierSettingsStatus(
          jevKeySet: providers.contains('jev'),
          geminiKeySet: providers.contains('google'));
}

Future<void> _pump(
  WidgetTester t,
  _Daemon client, {
  required bool mobile,
  double textScale = 1,
  double width = 340,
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
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: Scaffold(
        body: connection == null
            ? VaultScreen(client: client, embedded: !mobile)
            : ValueListenableBuilder<_Daemon>(
                valueListenable: connection,
                builder: (_, daemon, __) =>
                    VaultScreen(client: daemon, embedded: !mobile)),
      ),
    ),
  );
  await t.pumpAndSettle();
}

Future<void> _tap(WidgetTester t, Finder finder) async {
  await Scrollable.ensureVisible(t.element(finder), alignment: 0.5);
  await t.pumpAndSettle();
  await t.tap(finder);
  await t.pumpAndSettle();
}

Future<void> _textTap(WidgetTester t, String text) =>
    _tap(t, find.text(text).last);

Future<void> _enter(WidgetTester t, String key, String text) async {
  final field = find.descendant(
      of: find.byKey(ValueKey(key)), matching: find.byType(EditableText));
  await t.ensureVisible(field);
  await t.enterText(field, text);
  await t.testTextInput.receiveAction(TextInputAction.done);
  await t.pumpAndSettle();
}

void _testWithPlatform(
    String description, Future<void> Function(WidgetTester) body) {
  testWidgets(description, (t) async {
    try {
      await body(t);
    } finally {
      // The Flutter test binding verifies foundation globals before teardown.
      debugDefaultTargetPlatformOverride = null;
      t.view.reset();
    }
  });
}

void main() {
  const gate = ValueKey('vault-live-control');
  const apply = ValueKey('vault-apply-rules');
  const share = ValueKey('vault-rule-share');
  const url = 'https://api.example.com/status';
  const words = 'Allow the service status check.';

  _testWithPlatform('an unknown or failed global write never looks paused',
      (t) async {
    final client = _Daemon();
    final toggle = find.byKey(gate);
    final connection = ValueNotifier(client);
    addTearDown(connection.dispose);
    await _pump(t, client, mobile: false, connection: connection);

    expect(toggle, findsNothing);
    expect(find.textContaining('Update this daemon'), findsOneWidget);
    final other = _Daemon()
      ..gate = const VaultLiveControl(true, 'b')
      ..failWrite = true;
    connection.value = other;
    await t.pumpAndSettle();
    await _tap(t, toggle);
    expect(find.textContaining('Couldn’t confirm the change.'), findsOneWidget);
    expect(toggle, findsNothing);
    await _textTap(t, 'Reload');
    expect(t.widget<SettingsSwitch>(toggle).value, isTrue);

    other.failWrite = false;
    final pending = Completer<VaultLiveControl>();
    other.pendingWrite = pending;
    await t.tap(toggle);
    await t.pump();
    connection.value = client;
    await t.pumpAndSettle();
    pending.complete(const VaultLiveControl(false, 'c'));
    await t.pumpAndSettle();
    expect(toggle, findsNothing);
  });

  for (final mobile in [false, true]) {
    _testWithPlatform('save, re-consent, pause and revoke exact URL (mobile=$mobile)',
        (t) async {
      final client = _Daemon()..gate = const VaultLiveControl(true, 'gate');
      await _pump(t, client, mobile: mobile, textScale: mobile ? 2 : 1);

      final toggle = find.byKey(gate);
      expect(t.getTopLeft(toggle).dy,
          lessThan(t.getTopLeft(find.text('STAGING_TOKEN').first).dy));
      await _tap(t, toggle);
      expect(client.gate?.enabled, isFalse);
      expect(client.writes, isEmpty);
      await _textTap(t, 'STAGING_TOKEN');
      expect(find.text('Preview a request'), findsNothing);
      expect(find.text('Service'), findsNothing);

      await _textTap(t, 'Edit rules');
      if (mobile) {
        expect(find.byType(SettingsHeader), findsOneWidget);
        expect(
          find.ancestor(
            of: find.byType(AppField),
            matching: find.byType(GroupedTiles),
          ),
          findsNothing,
        );
      }
      await _enter(t, 'vault-rule-0', words);
      await _tap(t, find.byKey(apply));
      await _enter(t, 'vault-rule-url', 'https://api.example.com/old');
      if (mobile) {
        expect(
            t.widget<Btn>(find.widgetWithText(Btn, 'Save and apply')).disabled,
            isTrue);
      } else {
        await _textTap(t, 'Save and apply');
        expect(find.text('Turn this on to apply these rules.'), findsOneWidget);
      }
      expect(client.writes, isEmpty);
      await _tap(t, find.byKey(share));
      expect(t.widget<SettingsSwitch>(find.byKey(share)).value, isTrue);

      await _enter(t, 'vault-rule-url', url);
      expect(t.widget<SettingsSwitch>(find.byKey(share)).value, isFalse);
      await _tap(t, find.byKey(share));
      await _enter(t, 'vault-rule-0', '$words Never deploy.');
      expect(t.widget<SettingsSwitch>(find.byKey(share)).value, isFalse);
      expect(client.writes, isEmpty);

      await _tap(t, find.byKey(share));
      await _textTap(t, 'Save and apply');
      expect(client.writes.single.$1, 'STAGING_TOKEN');
      expect(client.writes.single.$2, 'r1');
      expect(client.writes.single.$3?.provider, 'google');
      expect(client.writes.single.$3?.url, url);
      expect(client.writes.single.$4, isTrue);
      expect(client.saved, ['$words Never deploy.']);
      expect(client.gate?.enabled, isFalse);
      expect(find.textContaining('Vault live approvals are paused.'),
          findsOneWidget);

      await _textTap(t, 'Ask every time');
      expect(client.writes.last.$2, 'r1x');
      expect(client.writes.last.$3, isNull);
      expect(client.writes.last.$4, isFalse);
      expect(client.saved, ['$words Never deploy.']);
      expect(find.textContaining('Saved text alone grants no access.'),
          findsOneWidget);
      expect(t.takeException(), isNull);
    });
  }

  _testWithPlatform('rules can be saved without a provider, without applying them',
      (t) async {
    final client = _Daemon()..providers = [];
    await _pump(t, client, mobile: true);
    await _textTap(t, 'STAGING_TOKEN');
    await _textTap(t, 'Edit rules');
    await _enter(t, 'vault-rule-0', words);
    await _textTap(t, 'Save rules');
    expect(client.saved, [words]);
    expect(client.writes.single.$3, isNull);
    expect(find.text(words), findsOneWidget);
  });

  for (final updated in [true, false]) {
    _testWithPlatform('legacy GitHub grant can only be revoked (updated=$updated)',
        (t) async {
      final client = _Daemon()
        ..policySupported = updated
        ..legacy = const VaultLiveScope('google', 'duke', 'example/repo')
        ..saved.add(words);
      await _pump(t, client, mobile: true);
      await _textTap(t, 'STAGING_TOKEN');
      expect(
          find.textContaining('duke can check example/repo'), findsOneWidget);
      expect(find.text('Edit rules'), findsNothing);
      await _textTap(t, 'Ask every time');
      expect(client.legacy, isNull);
      expect(client.saved, [words]);
      expect(client.writes, isEmpty);
      expect(client.legacyRevokes, ['STAGING_TOKEN']);
      expect(find.text('Edit rules'), updated ? findsOneWidget : findsNothing);
    });
  }

  _testWithPlatform('an open phone editor cannot write on the previous machine',
      (t) async {
    final client = _Daemon()
      ..evaluation = const VaultRuleEvaluation('google', url)
      ..saved.add(words);
    final other = _Daemon();
    final connection = ValueNotifier<_Daemon>(client);
    addTearDown(connection.dispose);
    await _pump(t, client, mobile: true, connection: connection);
    await _textTap(t, 'STAGING_TOKEN');
    connection.value = other;
    await t.pumpAndSettle();
    await _textTap(t, 'Ask every time');
    expect(find.textContaining('selected machine changed'), findsOneWidget);
    expect(client.writes, isEmpty);
    expect(other.writes, isEmpty);
  });

  _testWithPlatform('stale rules cannot overwrite a change from another device',
      (t) async {
    final client = _Daemon()..conflict = true;
    await _pump(t, client, mobile: false);
    await _textTap(t, 'STAGING_TOKEN');
    await _textTap(t, 'Edit rules');
    await _enter(t, 'vault-rule-0', words);
    await _textTap(t, 'Save rules');
    expect(
        find.textContaining('These rules changed elsewhere.'), findsOneWidget);
    expect(client.writes, isEmpty);
    client.saved.add('The newer rule.');
    await _textTap(t, 'Reload');
    await _textTap(t, 'Discard');
    expect(find.text('The newer rule.'), findsOneWidget);
  });

  _testWithPlatform('desktop: a rule shows what it allows, on a page of its own',
      (t) async {
    final client = _Daemon()
      ..evaluation = const VaultRuleEvaluation('google', url)
      ..saved.add(words);
    await _pump(t, client, mobile: false);
    await _textTap(t, 'STAGING_TOKEN');
    expect(find.text('PRODUCTION_TOKEN'), findsNothing);
    expect(find.text('GET $url'), findsOneWidget);
    expect(find.text('Classifier: Gemini'), findsOneWidget);
    expect(find.textContaining('runs without asking'), findsOneWidget);
    await _textTap(t, 'Vault');
    expect(find.text('PRODUCTION_TOKEN'), findsOneWidget);
  });

  _testWithPlatform(
      'desktop: without its classifier a check can only be turned off',
      (t) async {
    final client = _Daemon()
      ..providers = []
      ..evaluation = const VaultRuleEvaluation('google', url)
      ..saved.add(words);
    await _pump(t, client, mobile: false);
    await _textTap(t, 'STAGING_TOKEN');
    expect(find.text('Classifier: Gemini, key unavailable'), findsOneWidget);
    expect(find.text('Outcome: every request asks you.'), findsOneWidget);
    await _textTap(t, 'Edit rules');
    Btn save(String label) => t.widget<Btn>(find.widgetWithText(Btn, label));
    expect(save('Save and apply').disabled, isTrue);
    expect(find.textContaining('The classifier key is unavailable'),
        findsOneWidget);

    await _tap(t, find.byKey(apply));
    expect(t.widget<SettingsSwitch>(find.byKey(apply)).onChanged, isNull);
    expect(find.textContaining('Needs a classifier key'), findsOneWidget);
    await _textTap(t, 'Save rules');
    expect(client.writes.single.$3, isNull);
    expect(client.saved, [words]);
  });

  _testWithPlatform('desktop: a bad URL is refused beside the field',
      (t) async {
    final client = _Daemon();
    await _pump(t, client, mobile: false);
    await _textTap(t, 'STAGING_TOKEN');
    await _textTap(t, 'Edit rules');
    await _enter(t, 'vault-rule-0', words);
    await _tap(t, find.byKey(apply));
    await _enter(t, 'vault-rule-url', 'http://api.example.com/status');
    await _textTap(t, 'Save and apply');
    expect(find.textContaining('exact public HTTPS URL.'), findsOneWidget);
    expect(client.writes, isEmpty);
    final field = t.widget<EditableText>(find.descendant(
        of: find.byKey(const ValueKey('vault-rule-url')),
        matching: find.byType(EditableText)));
    expect(field.focusNode.hasFocus, isTrue);
  });

  _testWithPlatform('an unsupported daemon retains its original Vault', (t) async {
    final client = _Daemon()..missing = true;
    await _pump(t, client, mobile: true);
    await _textTap(t, 'PRODUCTION_TOKEN');
    expect(find.text('Approval rules unavailable'), findsOneWidget);
    expect(find.text('Edit rules'), findsNothing);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(find.text('STAGING_TOKEN'), findsOneWidget);
    expect(find.text('Remove'), findsNWidgets(2));
    expect(client.writes, isEmpty);
  });
}
