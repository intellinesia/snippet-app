import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/api.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/classifier_settings.dart';
import 'package:snippet/theme.dart';

class _ClassifierDaemon extends DaemonClient {
  _ClassifierDaemon({
    this.legacy = false,
    this.failure = false,
    String baseUrl = 'http://localhost:1',
  }) : super(baseUrl, 'test');
  final bool legacy, failure;
  bool geminiSet = false, saveFails = false;
  int ambientReads = 0;
  final writes = <(String?, String?)>[];

  @override
  Future<ClassifierSettingsStatus?> classifierSettings() async {
    if (failure) throw StateError('Do not surface raw errors');
    return legacy
        ? null
        : ClassifierSettingsStatus(jevKeySet: true, geminiKeySet: geminiSet);
  }

  @override
  Future<AmbientSettings> getAmbientSettings() async {
    ambientReads++;
    return AmbientSettings.fromJson({'watcher_key_set': true});
  }

  @override
  Future<ClassifierSettingsStatus> saveClassifierSettings({
    String? jevApiKey,
    String? geminiApiKey,
  }) async {
    writes.add((jevApiKey, geminiApiKey));
    if (saveFails) throw StateError('offline');
    geminiSet = geminiApiKey?.isNotEmpty ?? geminiSet;
    return ClassifierSettingsStatus(jevKeySet: true, geminiKeySet: geminiSet);
  }
}

Future<void> _show(WidgetTester t, _ClassifierDaemon c) async {
  await t.pumpWidget(MaterialApp(
    theme: buildAppTheme(),
    home: Scaffold(body: ClassifierSettings(client: c)),
  ));
  await t.pumpAndSettle();
}

void main() {
  test('only HTTPS and literal loopback HTTP can carry classifier keys',
      () async {
    for (final url in [
      'https://machine.example.invalid',
      'http://localhost:9000',
      'http://127.0.0.1:9000',
      'http://[::1]:9000',
    ]) {
      expect(DaemonClient(url, 'test').canWriteClassifierKeys, isTrue,
          reason: url);
    }

    final remote = DaemonClient('http://machine.example.invalid', 'test');
    expect(remote.canWriteClassifierKeys, isFalse);
    final blocked =
        isA<StateError>().having((e) => e.message, 'reason', contains('HTTPS'));
    await expectLater(
        remote.saveClassifierSettings(jevApiKey: 'fake-key'), throwsA(blocked));
    await expectLater(remote.saveClassifierSettings(geminiApiKey: 'fake-key'),
        throwsA(blocked));
    await expectLater(
        remote.setAmbientSettings(typesafeKey: 'fake-key'), throwsA(blocked));
  });

  testWidgets('remote HTTP shows only key status for old and new daemons',
      (t) async {
    for (final legacy in [false, true]) {
      final c = _ClassifierDaemon(
          legacy: legacy, baseUrl: 'http://machine.example.invalid');
      await _show(t, c);
      expect(
          find.text(
              'Use HTTPS or a local connection to change classifier keys.'),
          findsOneWidget);
      await t.tap(find.text('Jev'));
      await t.pumpAndSettle();
      expect(find.byType(EditableText), findsNothing);
      expect(find.text('Set'), findsOneWidget);
      expect(c.writes, isEmpty);
    }
  });

  testWidgets('changing paired machines discards an unsaved key draft',
      (t) async {
    final first = _ClassifierDaemon(baseUrl: 'http://localhost:1');
    final second = _ClassifierDaemon(baseUrl: 'http://localhost:2');
    await _show(t, first);
    await t.tap(find.text('Gemini'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(EditableText), 'synthetic-unsaved-key');
    await _show(t, second);
    expect(find.text('synthetic-unsaved-key'), findsNothing);
    expect(find.byType(EditableText), findsNothing);
    expect(first.writes, isEmpty);
    expect(second.writes, isEmpty);
  });

  testWidgets('write-only key form sends only the selected classifier',
      (t) async {
    final c = _ClassifierDaemon();
    await _show(t, c);
    await t.tap(find.text('Gemini'));
    await t.pumpAndSettle();
    final field = find.byType(EditableText);
    expect(t.widget<EditableText>(field).obscureText, isTrue);
    await t.enterText(field, 'synthetic-gemini-fixture');
    await t.pump(); // The form enables Save on the next frame.
    await t.tap(find.text('Save key'));
    await t.pumpAndSettle();
    expect(c.writes, [(null, 'synthetic-gemini-fixture')]);
    expect(find.text('synthetic-gemini-fixture'), findsNothing);
    expect(find.text('Gemini'), findsOneWidget);
    expect(c.ambientReads, 0);
  });

  testWidgets('a key that was not saved stays typed for another try',
      (t) async {
    final c = _ClassifierDaemon()..saveFails = true;
    await _show(t, c);
    await t.tap(find.text('Gemini'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(EditableText), 'synthetic-key');
    await t.pump();
    await t.tap(find.text('Save key'));
    await t.pumpAndSettle();
    expect(find.text('Couldn’t update the key.'), findsOneWidget);
    c.saveFails = false;
    await t.tap(find.text('Save key'));
    await t.pumpAndSettle();
    expect(c.writes, [(null, 'synthetic-key'), (null, 'synthetic-key')]);
    expect(find.byType(EditableText), findsNothing);
  });

  testWidgets(
      'a stale Vault shortcut cannot save a provider key on the old machine',
      (t) async {
    final c = _ClassifierDaemon();
    var current = true;
    await t.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        home: Scaffold(
          body: ClassifierSettings(client: c, isCurrent: () => current),
        )));
    await t.pumpAndSettle();
    await t.tap(find.text('Gemini'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(EditableText), 'synthetic-preview-key');
    await t.pump();
    current = false;
    await t.tap(find.text('Save key'));
    await t.pumpAndSettle();
    expect(c.writes, isEmpty);
    expect(find.text('The selected machine changed. Reopen API keys.'),
        findsOneWidget);
    expect(find.byType(EditableText), findsNothing);
  });

  testWidgets('only an unsupported daemon falls back to the existing Jev setup',
      (t) async {
    final unsupported = _ClassifierDaemon(legacy: true);
    await _show(t, unsupported);
    expect(find.text('Requires a newer daemon.'), findsOneWidget);
    expect(unsupported.ambientReads, 1);
    await t.tap(find.text('Jev'));
    await t.pumpAndSettle();
    expect(find.text('Voice Jev API key'), findsOneWidget);
    expect(find.textContaining('recent Lead chat and tool activity'),
        findsOneWidget);
    final error = _ClassifierDaemon(failure: true);
    await _show(t, error);
    expect(error.ambientReads, 0);
    expect(find.text('Couldn’t load API keys.'), findsOneWidget);
    expect(find.textContaining('raw errors'), findsNothing);
  });
}
