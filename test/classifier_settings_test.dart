import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/api.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/classifier_settings.dart';
import 'package:snippet/theme.dart';

class _ClassifierDaemon extends DaemonClient {
  _ClassifierDaemon({this.legacy = false, this.failure = false})
      : super('http://localhost:1', 'test');
  final bool legacy, failure;
  bool geminiSet = false;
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

  testWidgets('only an unsupported daemon falls back to the existing Jev setup',
      (t) async {
    final unsupported = _ClassifierDaemon(legacy: true);
    await _show(t, unsupported);
    expect(find.text('Requires a newer daemon.'), findsOneWidget);
    expect(unsupported.ambientReads, 1);
    final error = _ClassifierDaemon(failure: true);
    await _show(t, error);
    expect(error.ambientReads, 0);
    expect(find.text('Couldn’t load classifier settings.'), findsOneWidget);
    expect(find.textContaining('raw errors'), findsNothing);
  });
}
