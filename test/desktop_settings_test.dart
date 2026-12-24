import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/api.dart';
import 'package:snippet/desk/desk_seam.dart';
import 'package:snippet/desk/settings/desk_settings.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/settings_overlay.dart';
import 'package:snippet/desk_tokens.dart';
import 'package:snippet/settings_landing.dart';
import 'package:snippet/theme.dart';

import 'support/agent_shell_harness.dart';

final _list = find.byKey(const Key('settings-list'));
final _page = find.byKey(const Key('settings-content'));

String? _title(WidgetTester t) => t
    .widget<DeskSettingsHeader>(
        find.descendant(of: _page, matching: find.byType(DeskSettingsHeader)))
    .title;

Finder _row(SettingsPage p) => find.byKey(ValueKey('settings-row-${p.name}'));

Future<void> _ctrl(WidgetTester t, LogicalKeyboardKey key) async {
  await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  await t.sendKeyEvent(key);
  await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  await settle(t, 2);
}

Future<void> _openSettings(WidgetTester t) =>
    _ctrl(t, LogicalKeyboardKey.comma);

void _shell(String name, Future<void> Function(WidgetTester t) body,
    {Size size = const Size(1440, 900)}) {
  testWidgets(name, (t) async {
    late FakeDaemon d;
    await t.runAsync(() async => d = await FakeDaemon.start(
        extra: (path) => path == '/wakes' ? {'wakes': []} : null));
    await mountShell(t, d, size: size);
    await body(t);
    // Requests a page sent hold a timeout until they are answered.
    await settle(t, 12);
    await closeShell(t);
    await t.runAsync(() => d.server.close(force: true));
  });
}

class _Machine extends DaemonClient {
  _Machine() : super('http://127.0.0.1:1', 'tok');

  @override
  Future<ServerConfig> getConfig({bool force = false}) async =>
      ServerConfig.fromJson({'manual_approval': false});

  @override
  Future<bool> health({Duration timeout = const Duration(seconds: 2)}) async =>
      false;

  @override
  Future<List<SessionInfo>> sessions({String? folder, int? limit}) async =>
      const [];
}

void main() {
  _shell('fills the list and the reader, and Escape returns', (t) async {
    final reader = t.getRect(find.byKey(const ValueKey('shell-panes')));
    await _openSettings(t);
    expect(_list, findsOneWidget);
    expect(t.getRect(_page), reader);
    expect(DeskSeam.instance.stage.value!.toolOpen, isTrue);

    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(t, 2);
    expect(_list, findsNothing);
    expect(_page, findsNothing);
    expect(DeskSeam.instance.stage.value!.toolOpen, isFalse);
  });

  _shell('every page opens from the list; Wakes has its own screen', (t) async {
    await _openSettings(t);
    for (final (_, rows) in kSettingsGroups) {
      for (final r in rows) {
        if (r.page == SettingsPage.wakes) continue;
        await t.ensureVisible(_row(r.page));
        await t.tap(_row(r.page));
        await settle(t, 2);
        expect(_title(t), settingsPageLabel(r.page));
        expect(t.takeException(), isNull, reason: r.page.name);
      }
    }
    await t.ensureVisible(_row(SettingsPage.wakes));
    await t.tap(_row(SettingsPage.wakes));
    await settle(t);
    expect(_list, findsNothing);
    expect(find.byKey(const Key('wakes-list')), findsOneWidget);
  });

  _shell('search filters, Enter opens, Escape clears and then closes',
      (t) async {
    await _openSettings(t);
    final field = find.descendant(
        of: find.byKey(const Key('settings-search')),
        matching: find.byType(EditableText));
    await t.enterText(field, 'secrets');
    await t.pump();
    expect(find.byKey(const Key('settings-found-0')), findsOneWidget);
    expect(_row(SettingsPage.models), findsNothing);
    await t.testTextInput.receiveAction(TextInputAction.search);
    await settle(t, 2);
    expect(_title(t), 'Vault');

    await t.enterText(field, 'wombat');
    await t.pump();
    expect(find.byKey(const Key('settings-no-results')), findsOneWidget);
    expect(find.byKey(const Key('settings-search-all')), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(t, 2);
    expect(find.byKey(const Key('settings-no-results')), findsNothing);
    expect(_list, findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(t, 2);
    expect(_list, findsNothing);
  });

  _shell('a search lands on the row it names and lights it for two seconds',
      (t) async {
    await _openSettings(t);
    final field = find.descendant(
        of: find.byKey(const Key('settings-search')),
        matching: find.byType(EditableText));
    await t.enterText(field, 'fomt');
    await t.pump();
    expect(find.text('Theme and fonts, Type'), findsNWidgets(2));
    await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await t.testTextInput.receiveAction(TextInputAction.search);
    await settle(t, 2);
    expect(_title(t), 'Theme and fonts');

    final row = find.ancestor(
        of: find.byKey(const Key('appearance-code-font')),
        matching: find.byType(SettingsLandingRow));
    final fill = find.descendant(
        of: row,
        matching: find.byWidgetPredicate((w) =>
            w is DecoratedBox &&
            w.decoration is BoxDecoration &&
            (w.decoration as BoxDecoration).color == Desk.hoverFill));
    expect(fill, findsOneWidget);
    expect(
        find.ancestor(
            of: find.byElementPredicate(
                (e) => e == FocusManager.instance.primaryFocus!.context),
            matching: find.byKey(const Key('appearance-code-font'))),
        findsOneWidget);
    await t.pump(const Duration(milliseconds: 2100));
    expect(fill, findsNothing);
  });

  _shell('Down then Enter opens the next page', (t) async {
    await _openSettings(t);
    await t.tap(_row(SettingsPage.general));
    await settle(t, 2);
    await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(t, 2);
    expect(_title(t), 'Inference profiles');
    await t.sendKeyEvent(LogicalKeyboardKey.end);
    await t.sendKeyEvent(LogicalKeyboardKey.space);
    await settle(t, 2);
    expect(_title(t), 'Theme and fonts');
  });

  _shell('Accounts opens API keys in place and Escape goes back one step',
      (t) async {
    await _openSettings(t);
    await t.tap(_row(SettingsPage.accounts));
    await settle(t, 2);
    await t.tap(find.byKey(const Key('accounts-api-keys')));
    await settle(t, 3);
    expect(_title(t), 'API keys');
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(t, 2);
    expect(_title(t), 'Accounts');
  });

  _shell('closing Settings asks before it drops an unsaved key', (t) async {
    await _openSettings(t);
    await t.tap(_row(SettingsPage.webSearch));
    await settle(t, 8);
    final key = find.descendant(of: _page, matching: find.byType(EditableText));
    await t.enterText(key, 'exa-private');
    await _ctrl(t, LogicalKeyboardKey.keyW);
    await settle(t, 2);
    expect(find.text('Discard changes?'), findsOneWidget);
    await t.tap(find.text('Keep editing'));
    await settle(t, 3);
    expect(_page, findsOneWidget);
    expect(t.widget<EditableText>(key).controller.text, 'exa-private');

    await _ctrl(t, LogicalKeyboardKey.keyW);
    await settle(t, 2);
    await t.tap(find.text('Discard'));
    await settle(t, 3);
    expect(_page, findsNothing);
  });

  _shell('Ctrl+W closes Settings and reopening lands on the last page',
      (t) async {
    await _openSettings(t);
    await t.tap(_row(SettingsPage.memory));
    await settle(t, 2);
    await _ctrl(t, LogicalKeyboardKey.keyW);
    expect(_list, findsNothing);
    await _openSettings(t);
    expect(_title(t), 'Memory');
  });

  _shell('a floating list closes on a pick, and Escape closes it first',
      (t) async {
    await _openSettings(t);
    bool floating() => DeskSeam.instance.stage.value!.listShown;
    expect(floating(), isFalse);

    await _ctrl(t, LogicalKeyboardKey.keyB);
    expect(floating(), isTrue);
    await t.tap(_row(SettingsPage.usage));
    await settle(t, 2);
    expect(floating(), isFalse);
    expect(_title(t), 'Usage');

    await _ctrl(t, LogicalKeyboardKey.keyB);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(t, 2);
    expect(floating(), isFalse);
    expect(_page, findsOneWidget);
  }, size: const Size(880, 900));

  testWidgets('Machines reflows at 200% text and the list scrolls to its end',
      (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    SharedPreferences.setMockInitialValues({});
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1440, 900);
    addTearDown(t.view.reset);
    const inst =
        Instance(name: 'canvas-qa', url: 'http://127.0.0.1:1', token: 'tok');
    final model = DeskSettings(
        page: SettingsPage.general, onClose: () {}, onWakes: () {});
    await t.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      builder: (c, child) => MediaQuery(
        data: MediaQuery.of(c).copyWith(textScaler: const TextScaler.linear(2)),
        child: child!,
      ),
      home: Scaffold(
        body: Row(children: [
          SizedBox(width: 412, child: DeskSettingsList(model: model)),
          Expanded(
            child: DeskSettingsPage(
              model: model,
              host: SettingsHost(
                client: _Machine(),
                instances: const [inst],
                active: inst,
                onRemove: (_) {},
                page: SettingsPage.general,
                onPage: model.open,
              ),
            ),
          ),
        ]),
      ),
    ));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    final name = t.getRect(find.text('canvas-qa').last);
    final status = t.getRect(find.text('Offline'));
    expect(status.top, greaterThanOrEqualTo(name.bottom));
    expect(find.text('Manage'), findsOneWidget);

    await t.scrollUntilVisible(_row(SettingsPage.appearance), 40,
        scrollable: find.descendant(
            of: find.byKey(const Key('settings-list-rows')),
            matching: find.byType(Scrollable)));
    await t.ensureVisible(_row(SettingsPage.appearance));
    await t.pumpAndSettle();
    expect(t.getRect(_row(SettingsPage.appearance)).bottom,
        lessThanOrEqualTo(t.getRect(_list).bottom));
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox.shrink());
    model.dispose();
    debugDefaultTargetPlatformOverride = null;
  });
}
