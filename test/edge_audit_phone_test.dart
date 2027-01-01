import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/api.dart';
import 'package:snippet/screens/desktop_shell.dart';
import 'package:snippet/screens/mobile_shell.dart' show MobileShell;
import 'package:snippet/screens/shell_models.dart' show MobileHome;
import 'package:snippet/theme.dart';
import 'package:snippet/widgets.dart' show AppIcon;

import 'support/agent_shell_harness.dart' show settle;
import 'support/cap_daemon.dart';
import 'support/edge_audit.dart';

// The phone, with the same sample sessions, chats, tasks and artifacts as
// the desktop test, measured page by page: every word and icon inside the
// screen's side margins, and icons on their words' centre line. Only named
// exceptions may cross a margin.

const _margin = 16.0;

List<EdgeExemption> _exempt() => [
      centredExemption,
      EdgeExemption(
          'the canvas bar centres its back arrow on the title and the line '
          'under it together, as a two-line Android bar does',
          (e) =>
              e.widget is AppIcon &&
              (e.widget as AppIcon).name == 'arrow-left' &&
              find
                  .ancestor(
                      of: find.byElementPredicate((x) => x == e),
                      matching: find.byWidgetPredicate((w) =>
                          w is Semantics && w.properties.label == 'Back from canvas'))
                  .evaluate()
                  .isNotEmpty),
      EdgeExemption('a centred divider such as the day runs across the page',
          (e) =>
              e.widget is RichText &&
              const {'Today', 'Yesterday'}
                  .contains((e.widget as RichText).text.toPlainText())),
    ];

/// What each home lists that is opened and measured too.
const _items = {
  MobileHome.home: ['Rust PR Reviewer', 'Alpha.19 launch'],
  MobileHome.tasks: ['Fix message-items crash', 'Tighten the desktop sidebar rows', 'Ship the iOS runner', 'Write the alpha.19 release notes'],
  MobileHome.chats: ['Desktop sidebar polish', 'Release notes for alpha.19', 'Fix websocket reconnect'],
  MobileHome.agents: ['Snippet', 'Docs Writer', 'Test Runner'],
  // A web page's body is a web view, which tests can't draw; its header is
  // the document's, measured with the release notes.
  MobileHome.artifacts: ['Release notes for alpha.19', 'Sidebar layout plan'],
};

void main() {
  for (final (size, scale) in const [
    (Size(360, 740), 1.0),
    (Size(430, 932), 1.0),
    (Size(390, 844), 1.6),
  ]) {
    testWidgets(
        'every phone page sits inside its margins, '
        '${size.width.round()} wide${scale == 1 ? '' : ', text x$scale'}',
        semanticsEnabled: false, timeout: const Timeout(Duration(minutes: 3)), (t) async {
      SharedPreferences.setMockInitialValues({});
      capFlags
        ..clear()
        ..addAll(['BUSY', 'LANES', 'MIXED', 'NOTES', 'PRS']);
      await ThemeManager.instance.setName('quiet');
      final daemon = await t.runAsync(() => CapDaemon.start());
      HttpOverrides.global = null;
      final onError = FlutterError.onError;
      FlutterError.onError = (d) {
        if (d.exceptionAsString().contains('audioplayers')) return;
        onError?.call(d);
      };
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      DaemonClient.wsConnector =
          (uri, {connectTimeout, pingInterval}) => CapSocket(uri);
      SharedPreferences.setMockInitialValues({
        'instances':
            '[{"name":"Local","url":"${daemon!.url}","token":"tok"}]',
      });
      t.platformDispatcher.textScaleFactorTestValue = scale;
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = size;
      final problems = <String>[];
      final seen = <String>[];
      final skipped = <String>[];
      try {
        await t.pumpWidget(MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: buildAppTheme(),
            home: const DesktopShell()));
        await settle(t, 10);

        // A chat or session is measured against its message box; any
        // other page against the screen's margins.
        (double, double) edges() {
          final hint = find.textContaining('Message ', findRichText: true).hitTestable();
          if (hint.evaluate().isNotEmpty) {
            final card = find.ancestor(of: hint.last, matching: find.byType(DecoratedBox));
            if (card.evaluate().isNotEmpty) {
              final r = t.getRect(card.last);
              if (r.width > size.width * .6) return (r.left, r.right);
            }
          }
          return (_margin, size.width - _margin);
        }

        Future<void> visit(String place) async {
          seen.add(place);
          final error = t.takeException();
          if (error != null) {
            problems.add('$place: ${error is FlutterError ? error.toStringDeep().split('\n').where((l) => l.contains('overflowed') || l.contains('creator')).take(3).join(' ') : error}');
          }
          for (final i in edgeAudit(t,
              within: find.byType(MaterialApp),
              left: edges().$1,
              right: edges().$2,
              exempt: _exempt())) {
            problems.add('$place: $i');
          }
        }

        for (final home in MobileHome.values) {
          final shell = find.byType(MobileShell);
          if (shell.evaluate().isEmpty) break;
          t.widget<MobileShell>(shell).onMobileHome(home);
          await settle(t, home == MobileHome.tasks ? 12 : 4);
          await visit(home.label);
          for (final item in _items[home] ?? const <String>[]) {
            final f = find.textContaining(item, findRichText: true).hitTestable();
            if (f.evaluate().isEmpty) {
              skipped.add('${home.label}: $item');
              continue;
            }
            await t.tap(f.first, warnIfMissed: false);
            await settle(t, home == MobileHome.tasks ? 14 : 6);
            await visit('${home.label}, $item');
            await t.binding.handlePopRoute();
            await settle(t, 4);
            if (find.byType(MobileShell).evaluate().isNotEmpty) {
              t.widget<MobileShell>(find.byType(MobileShell)).onMobileHome(home);
              await settle(t, 3);
            }
          }
        }
      } finally {
        await t.pumpWidget(const SizedBox.shrink());
        // A request still open runs out its 30s wait.
        await t.pump(const Duration(seconds: 31));
        FlutterError.onError = onError;
        debugDefaultTargetPlatformOverride = null;
        DaemonClient.wsConnector = null;
        t.platformDispatcher.clearTextScaleFactorTestValue();
        await t.runAsync(() => daemon.server.close(force: true));
        t.view.reset();
      }
      expect(seen, isNotEmpty);
      expect(skipped, isEmpty, reason: 'the sample data should show every page');
      expect(problems, isEmpty, reason: problems.join('\n'));
    });
  }
}
