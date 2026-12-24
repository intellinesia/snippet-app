import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/api.dart';
import 'package:snippet/desk/settings/desk_settings.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/settings_overlay.dart';
import 'package:snippet/settings_form.dart';
import 'package:snippet/theme.dart';
import 'package:snippet/vault_rules.dart';

class _Machine extends DaemonClient {
  _Machine([String url = 'http://127.0.0.1:1']) : super(url, 'tok');

  final keep = <Completer<void>>[];
  final profiles = <Completer<void>>[];
  final deletes = <String>[];
  bool deleteFails = true;

  @override
  Future<ServerConfig> getConfig({bool force = false}) async =>
      ServerConfig.fromJson({
        'keep_task_profile': true,
        'profiles': [
          {'name': 'opus', 'provider': 'anthropic', 'model': 'claude-opus'},
        ],
      });

  @override
  Future<void> setKeepTaskProfile(bool on) => (keep..add(Completer())).last.future;

  @override
  Future<Map<String, dynamic>> reasoningSpec(
      String provider, String model) async {
    if (effortFails) throw StateError('offline');
    return {};
  }

  bool effortFails = false;

  @override
  Future<String> putProfile({
    String? name,
    required String provider,
    String? baseUrl,
    required String model,
    String? apiKey,
    String? reasoningEffort,
    bool? supportsImages,
    int? contextWindow,
    int? compactAtPct,
    bool? stream,
    bool? xSearch,
    bool setActive = false,
  }) =>
      (profiles..add(Completer())).last.future.then((_) => 'opus');

  @override
  Future<void> deleteProfile(String name) async {
    deletes.add(name);
    if (deleteFails) throw StateError('offline');
  }

  @override
  Future<VaultRuleDocument?> vaultRules(String name) async =>
      VaultRuleDocument(name, 'r1', const ['Allow the status check.'],
          policySupported: true, liveProviders: const ['jev']);

  @override
  Future<List<String>> vaultList() async => ['STAGING_TOKEN'];

  final stored = <String>[];

  @override
  Future<void> vaultSet(String name, String value) async => stored.add(name);

  @override
  Future<void> vaultDelete(String name) async {
    deletes.add(name);
    if (deleteFails) throw StateError('offline');
  }
}

class _VoiceMachine extends _Machine {
  _VoiceMachine() : super('http://127.0.0.1:2');
  bool down = true;

  @override
  Future<AmbientSettings> getAmbientSettings() async =>
      AmbientSettings.fromJson({'watcher_key_set': true});

  @override
  Future<AmbientTuning> ambientTuning() async =>
      throw 'Failed to load attention profile (HTTP 404)';

  @override
  Future<RecordingPolicy?> getRecording() async =>
      down ? throw 'Failed to load recording policy (HTTP 500)' : null;
}

class _Bench {
  _Bench(SettingsPage page) {
    model = DeskSettings(
        page: page, onClose: () => closed++, onWakes: () => wakes++);
  }
  late final DeskSettings model;
  final client = ValueNotifier(_Machine());
  int closed = 0, wakes = 0;
}

void _bench(String name, SettingsPage page,
    Future<void> Function(WidgetTester t, _Bench b) body) {
  testWidgets(name, (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    SharedPreferences.setMockInitialValues({});
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1440, 1000);
    final b = _Bench(page);
    await t.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
        body: Focus(
          onKeyEvent: b.model.onKey,
          child: Row(children: [
            SizedBox(width: 320, child: DeskSettingsList(model: b.model)),
            Expanded(
              child: ValueListenableBuilder(
                valueListenable: b.client,
                builder: (_, client, __) => DeskSettingsPage(
                  model: b.model,
                  host: SettingsHost(
                    client: client,
                    instances: const [],
                    active: null,
                    onRemove: (_) {},
                    page: page,
                    onPage: b.model.open,
                  ),
                ),
              ),
            ),
          ]),
        ),
      ),
    ));
    await t.pumpAndSettle();
    try {
      await body(t, b);
      expect(t.takeException(), isNull);
    } finally {
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 10));
      b.model.dispose();
      debugDefaultTargetPlatformOverride = null;
      t.view.reset();
    }
  });
}

Finder _row(SettingsPage p) => find.byKey(ValueKey('settings-row-${p.name}'));

Finder _field(String label) => find.descendant(
    of: find.widgetWithText(SettingsRow, label),
    matching: find.byType(EditableText));

String _text(WidgetTester t, String label) =>
    t.widget<EditableText>(_field(label)).controller.text;

Future<void> _press(WidgetTester t, String label) async {
  await t.tap(find.text(label).last);
  await t.pumpAndSettle();
}

void main() {
  _bench('every way out asks before an edit is lost', SettingsPage.models,
      (t, b) async {
    await _press(t, 'opus');
    await t.enterText(_field('Model'), 'claude-next');
    await t.pump();

    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(find.text('Discard changes?'), findsOneWidget);
    await _press(t, 'Keep editing');
    expect(_text(t, 'Model'), 'claude-next');

    await t.tap(find.byKey(const Key('settings-crumb-back')));
    await t.pumpAndSettle();
    await _press(t, 'Keep editing');
    await t.tap(_row(SettingsPage.vault));
    await t.pumpAndSettle();
    await _press(t, 'Keep editing');
    expect(b.model.page, SettingsPage.models);
    expect(_text(t, 'Model'), 'claude-next');

    await t.tap(_row(SettingsPage.vault));
    await t.pumpAndSettle();
    await _press(t, 'Discard');
    expect(b.model.page, SettingsPage.vault);
    expect(b.model.breadcrumb.guard.dirty, isFalse);
  });

  _bench('an untouched form leaves without a question', SettingsPage.models,
      (t, b) async {
    await _press(t, 'opus');
    b.model.escape();
    await t.pumpAndSettle();
    expect(find.text('Discard changes?'), findsNothing);
    expect(find.text('Save changes'), findsNothing);
    expect(b.closed, 0);
    b.model.escape();
    await t.pumpAndSettle();
    expect(b.closed, 1);
  });

  _bench('a refused profile stays in the form, unsaved', SettingsPage.models,
      (t, b) async {
    await _press(t, 'opus');
    await t.enterText(_field('Model'), '');
    await t.pump();
    await _press(t, 'Save changes');
    expect(b.client.value.profiles, isEmpty);
    expect(t.widget<EditableText>(_field('Model')).focusNode.hasFocus, isTrue);

    await t.enterText(_field('Model'), 'claude-next');
    await t.pump();
    await t.tap(find.text('Save changes'));
    await t.pump();
    b.client.value.profiles.single.completeError(StateError('no such model'));
    await t.pumpAndSettle();
    expect(find.textContaining("Couldn't save"), findsOneWidget);
    expect(_text(t, 'Model'), 'claude-next');
    expect(b.model.breadcrumb.guard.dirty, isTrue);

    await t.tap(find.text('Save changes'));
    await t.pump();
    b.client.value.profiles.last.complete();
    await t.pumpAndSettle();
    expect(b.model.breadcrumb.guard.dirty, isFalse);
  });

  _bench('a switch shows its new value, then goes back if refused',
      SettingsPage.models, (t, b) async {
    bool on() => t.widget<SettingsSwitch>(find.byType(SettingsSwitch)).value;
    final keep = b.client.value.keep;
    expect(on(), isTrue);
    await t.tap(find.byType(SettingsSwitch));
    await t.pump();
    expect(on(), isFalse);

    keep.single.completeError(StateError('offline'));
    await t.pumpAndSettle();
    expect(on(), isTrue);
    expect(find.text("Couldn't save"), findsOneWidget);

    await t.tap(find.text('Retry'));
    await t.pump();
    expect(on(), isFalse);
    expect(find.text("Couldn't save"), findsNothing);
    keep.last.complete();
    await t.pumpAndSettle();
    expect(on(), isFalse);
    expect(keep, hasLength(2));
  });

  _bench('a secret stays listed until it is really removed',
      SettingsPage.vault, (t, b) async {
    final client = b.client.value;
    await _press(t, 'Remove');
    expect(find.textContaining('Remove STAGING_TOKEN?', findRichText: true),
        findsWidgets);
    await _press(t, 'Remove');
    expect(client.deletes, ['STAGING_TOKEN']);
    expect(find.text('STAGING_TOKEN'), findsOneWidget);
    expect(find.text("Couldn't remove STAGING_TOKEN"), findsOneWidget);
    client.deleteFails = false;
    await _press(t, 'Retry');
    expect(find.text('No secrets yet'), findsOneWidget);
  });

  _bench('Escape asks about edited rules, then returns to their secret',
      SettingsPage.vault, (t, b) async {
    await _press(t, 'STAGING_TOKEN');
    await _press(t, 'Edit rules');
    await t.enterText(find.byType(EditableText).last, 'Allow deploys.');
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    await _press(t, 'Discard');
    expect(find.text('Edit rules'), findsNothing);
    expect(
        find.ancestor(
            of: find.byWidget(
                FocusManager.instance.primaryFocus!.context!.widget),
            matching: find.byKey(const ValueKey('secret-STAGING_TOKEN'))),
        findsOneWidget);
  });

  _bench('another machine starts with an empty form', SettingsPage.vault,
      (t, b) async {
    await _press(t, 'Add secret');
    await t.enterText(_field('Name'), 'NEW_KEY');
    await t.enterText(_field('Value'), 'private');
    expect(b.model.breadcrumb.guard.dirty, isTrue);
    b.client.value = _Machine('http://127.0.0.1:2');
    await t.pumpAndSettle();
    expect(find.text('NEW_KEY'), findsNothing);
    expect(b.model.breadcrumb.guard.dirty, isFalse);
  });

  _bench('effort levels that could not be checked are not offered',
      SettingsPage.models, (t, b) async {
    b.client.value.effortFails = true;
    await _press(t, 'opus');
    expect(find.text("Couldn't check effort levels"), findsOneWidget);
    await _press(t, 'Default');
    expect(find.text('High'), findsNothing);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    b.client.value.effortFails = false;
    await _press(t, 'Retry');
    expect(find.text("Couldn't check effort levels"), findsNothing);
  });

  _bench('a secret is named correctly before it is stored or replaced',
      SettingsPage.vault, (t, b) async {
    await _press(t, 'Add secret');
    await t.enterText(_field('Name'), '1 key');
    await t.enterText(_field('Value'), 'private');
    await _press(t, 'Save secret');
    expect(find.textContaining('letters, numbers'), findsOneWidget);
    await t.enterText(_field('Name'), 'staging_token');
    await _press(t, 'Save secret');
    expect(find.textContaining('already exists'), findsOneWidget);
    expect(b.client.value.stored, isEmpty);
    await _press(t, 'Save secret');
    expect(b.client.value.stored, ['STAGING_TOKEN']);
  });

  _bench('a profile that could not be deleted says so and retries',
      SettingsPage.models, (t, b) async {
    await t.tap(find.text('opus'));
    await t.pumpAndSettle();
    await t.tap(find.text('Delete profile'));
    await t.pumpAndSettle();
    await t.tap(find.text('Delete').last);
    await t.pumpAndSettle();
    expect(find.text("Couldn't delete opus"), findsOneWidget);
    b.client.value.deleteFails = false;
    await t.tap(find.text('Retry'));
    await t.pumpAndSettle();
    expect(b.client.value.deletes, ['opus', 'opus']);
    expect(find.text('Delete profile'), findsNothing);
  });

  _bench('Voice names a part that did not load, not one the service lacks',
      SettingsPage.voice, (t, b) async {
    final voice = _VoiceMachine();
    b.client.value = voice;
    await t.pumpAndSettle();
    expect(find.text("Couldn't load attention settings"), findsNothing);
    final failed = find.text("Couldn't load recording settings");
    await t.ensureVisible(failed);
    voice.down = false;
    await t.tap(find.text('Retry'));
    await t.pumpAndSettle();
    expect(failed, findsNothing);
  });
}
