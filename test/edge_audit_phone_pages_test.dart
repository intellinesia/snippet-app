import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/api.dart';
import 'package:snippet/screens/desktop_shell.dart';
import 'package:snippet/theme.dart';
import 'package:snippet/widgets.dart' show AppIcon;

import 'support/agent_shell_harness.dart' show settle;
import 'support/cap_daemon.dart';
import 'support/edge_audit.dart';

// The phone's deeper pages, sheets and menus, reached the way a person
// reaches them: settings and each of its pages from home; a session's
// actions sheet and everything under it (lanes, wakes, hand off, fork,
// history, and the workspace's changes, Git, files, the file viewer and
// editor, shared files, pull requests and processes); the composer's
// sheet and a message's menu. Every word and icon inside the screen's
// side margins, or a chat's message box, and icons on their words'
// centre line.

const _margin = 16.0;

List<EdgeExemption> _exempt() => [
      centredExemption,
      EdgeExemption('a centred divider such as the day runs across the page',
          (e) =>
              e.widget is RichText &&
              const {'Today', 'Yesterday'}
                  .contains((e.widget as RichText).text.toPlainText())),
    ];

/// Where each page is, as taps from home (`home:`) or from the open
/// session (`session:`). `@name` taps the icon of that name, `~words`
/// long-presses the words, anything else taps the words.
final _paths = <String, List<String>>{
  'settings': ['home:', '@settings'],
  // The phone names the machines row by the machine, and profiles short.
  for (final (page, row) in const [
    ('Machines', 'Local'), ('Inference profiles', 'Profiles'),
    ('Routing', 'Routing'), ('Accounts', 'Accounts'), ('Usage', 'Usage'),
    ('Memory', 'Memory'), ('Wakes', 'Wakes'), ('Vault', 'Vault'),
    ('Web search', 'Web search'), ('Voice', 'Voice'),
    ('Appearance', 'Appearance'),
  ])
    'settings, $page': ['home:', '@settings', row],
  'the actions sheet': ['session:', '@more-horizontal'],
  'lanes': ['session:', '@more-horizontal', 'Lanes'],
  'wakes': ['session:', '@more-horizontal', 'When this session wakes'],
  'all wakes': ['session:', '@more-horizontal', 'Every wake on this'],
  'hand off': ['session:', '@more-horizontal', 'Hand off'],
  'fork': ['session:', '@more-horizontal', 'Fork from here'],
  'history': ['session:', '@more-horizontal', 'History'],
  'workspace': ['session:', '@more-horizontal', 'Workspace'],
  'files changed': ['session:', '@more-horizontal', 'Workspace', 'Changes'],
  'a file changed': ['session:', '@more-horizontal', 'Workspace', 'Changes', 'sidebar.dart'],
  'git': ['session:', '@more-horizontal', 'Workspace', 'Git'],
  'files': ['session:', '@more-horizontal', 'Workspace', 'Browse the workspace'],
  'the file viewer': ['session:', '@more-horizontal', 'Workspace', 'Browse the workspace', 'README.md'],
  'the file viewer, code': ['session:', '@more-horizontal', 'Workspace', 'Browse the workspace', 'pubspec.yaml'],
  'the editor': ['session:', '@more-horizontal', 'Workspace', 'Browse the workspace', 'pubspec.yaml', '@more-horizontal', 'Edit'],
  'a file\u2019s menu': ['session:', '@more-horizontal', 'Workspace', 'Browse the workspace', 'pubspec.yaml', '@more-horizontal'],
  'a pull request, further down': ['session:', '@more-horizontal', 'Workspace', 'Pull requests', 'Sidebar rows at 36px', '^'],
  'git, further down': ['session:', '@more-horizontal', 'Workspace', 'Git', '^'],
  'shared files': ['session:', '@more-horizontal', 'Workspace', 'Shared'],
  'pull requests': ['session:', '@more-horizontal', 'Workspace', 'Pull requests'],
  'a pull request': ['session:', '@more-horizontal', 'Workspace', 'Pull requests', 'Sidebar rows at 36px'],
  'a pull request with failing checks': ['session:', '@more-horizontal', 'Workspace', 'Pull requests', 'iOS runner and icons'],
  'processes': ['session:', '@more-horizontal', 'Workspace', 'Processes'],
  'the composer\u2019s sheet': ['session:', '@plus'],
  'a message\u2019s menu': ['session:', '~Light looks right'],
};

void main() {
  for (final (size, scale) in const [
    (Size(360, 740), 1.0),
    (Size(430, 932), 1.0),
    (Size(390, 844), 1.6),
  ]) {
    testWidgets(
        'the phone\u2019s deeper pages, sheets and menus sit inside their '
        'margins, ${size.width.round()} wide${scale == 1 ? '' : ', text x$scale'}',
        timeout: const Timeout(Duration(minutes: 8)), (t) async {
      SharedPreferences.setMockInitialValues({});
      capFlags
        ..clear()
        ..addAll(['BUSY', 'LANES', 'MIXED', 'NOTES', 'PRS']);
      await ThemeManager.instance.setName('quiet');
      final daemon = await t.runAsync(() => CapDaemon.start());
      HttpOverrides.global = null;
      final onError = FlutterError.onError;
      final details = <String>[];
      FlutterError.onError = (d) {
        if (d.exceptionAsString().contains('audioplayers')) return;
        details.add(d.toString());
        onError?.call(d);
      };
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      DaemonClient.wsConnector =
          (uri, {connectTimeout, pingInterval}) => CapSocket(uri);
      t.platformDispatcher.textScaleFactorTestValue = scale;
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = size;
      final problems = <String>[];
      final missed = <String>[];
      try {
        for (final MapEntry(key: place, value: path) in _paths.entries) {
          // Each page from a fresh start, so no page depends on another.
          SharedPreferences.setMockInitialValues({
            'instances':
                '[{"name":"Local","url":"${daemon!.url}","token":"tok"}]',
          });
          await t.pumpWidget(MaterialApp(
              key: ValueKey(place),
              debugShowCheckedModeBanner: false,
              theme: buildAppTheme(),
              home: const DesktopShell()));
          await settle(t, 8);
          if (path.first == 'session:') {
            final home = find.byWidgetPredicate((w) => w is AppIcon && w.name == 'sessions').hitTestable();
            if (home.evaluate().isNotEmpty) {
              await t.tap(home.first, warnIfMissed: false);
              await settle(t, 4);
            }
            final s = find.textContaining('Desktop sidebar polish', findRichText: true).hitTestable();
            if (s.evaluate().isEmpty) {
              missed.add('$place: the session');
              continue;
            }
            await t.tap(s.first, warnIfMissed: false);
            await settle(t, 6);
          }
          var ok = true;
          for (final step in path.skip(1)) {
            // `^` scrolls the page on, to measure what sits further down.
            if (step == '^') {
              final lists = find
                  .byWidgetPredicate((w) => w is Scrollable && w.axis == Axis.vertical)
                  .hitTestable();
              if (lists.evaluate().isNotEmpty) {
                await t.drag(lists.last, Offset(0, -size.height * .7), warnIfMissed: false);
                await settle(t, 3);
              }
              continue;
            }
            final Finder f;
            if (step.startsWith('@')) {
              f = find.byWidgetPredicate((w) => w is AppIcon && w.name == step.substring(1)).hitTestable();
            } else {
              f = find.textContaining(step.replaceFirst('~', ''), findRichText: true).hitTestable();
            }
            // A long sheet or page builds only what shows: scroll it.
            for (var i = 0; i < 6 && f.evaluate().isEmpty; i++) {
              final lists = find
                  .byWidgetPredicate((w) => w is Scrollable && w.axis == Axis.vertical)
                  .hitTestable();
              if (lists.evaluate().isEmpty) break;
              await t.drag(lists.last, const Offset(0, -300), warnIfMissed: false);
              await settle(t, 2);
            }
            if (f.evaluate().isEmpty) {
              missed.add('$place: $step');
              ok = false;
              break;
            }
            if (step.startsWith('~')) {
              await t.longPress(f.last, warnIfMissed: false);
            } else {
              await t.tap(f.last, warnIfMissed: false);
            }
            await settle(t, 8);
          }
          if (!ok) continue;
          final error = t.takeException();
          if (error != null) {
            // What went wrong and which widget, from the framework's report.
            final lines = details.join('\n').split('\n').map((l) => l.trim());
            problems.add('$place: ${[
              for (final l in lines)
                if (l.contains('overflowed') || l.contains('No Material') || l.contains('file:///')) l
            ].take(3).join(' ')}');
          }
          details.clear();
          // A chat under a sheet is not measured against the sheet: the
          // sheet's own words against the margins, the chat's against its
          // box when no sheet covers it.
          var left = _margin, right = size.width - _margin;
          final hint = find.textContaining('Message ', findRichText: true).hitTestable();
          if (hint.evaluate().isNotEmpty && path.length == 2 && path.first == 'session:' && !path[1].startsWith('@')) {
            final card = find.ancestor(of: hint.last, matching: find.byType(DecoratedBox));
            if (card.evaluate().isNotEmpty) {
              final r = t.getRect(card.last);
              left = r.left;
              right = r.right;
            }
          }
          for (final i in edgeAudit(t,
              within: find.byType(MaterialApp),
              left: left,
              right: right,
              exempt: _exempt())) {
            problems.add('$place: $i');
          }
        }
      } finally {
        await t.pumpWidget(const SizedBox.shrink());
        await t.pump(const Duration(seconds: 31));
        FlutterError.onError = onError;
        debugDefaultTargetPlatformOverride = null;
        DaemonClient.wsConnector = null;
        t.platformDispatcher.clearTextScaleFactorTestValue();
        await t.runAsync(() => daemon!.server.close(force: true));
        t.view.reset();
      }
      expect(missed, isEmpty, reason: 'every page should be reachable');
      expect(problems, isEmpty, reason: problems.join('\n'));
    });
  }
}
