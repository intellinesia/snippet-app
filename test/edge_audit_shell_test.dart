import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/api.dart';
import 'package:snippet/github_models.dart' show GithubStatus;
import 'package:snippet/composer/desktop_composer.dart' show DeskComposerCard;
import 'package:snippet/desk/desk_rail.dart' show DeskToolButton;
import 'package:snippet/desk/reader/reader_header.dart' show ReaderBox;
import 'package:snippet/screens/pull_request_detail.dart' show DesktopPrDetailScreen;
import 'package:snippet/desk/wakes/wake_reader.dart' show WakeReader;
import 'package:snippet/desk/artifacts/artifact_document.dart' show ArtifactDocument;
import 'package:snippet/desk/artifacts/desk_artifacts_page.dart' show DeskArtifactsPage;
import 'package:snippet/desk/desk_status_row.dart' show DeskFoldHeading;
import 'package:snippet/desk/panels/panel_parts.dart' show PanelTitleBar, kPanelSide;
import 'package:snippet/screens/settings_panel.dart' show SettingsSectionView;
import 'package:snippet/screens/desktop_shell.dart';
import 'package:snippet/screens/file_viewer.dart' show FileViewer;
import 'package:snippet/turn_changes_card.dart' show TurnChangesCard;
import 'package:snippet/screens/session_rail.dart'
    show setSessionRailCollapsed, sessionRailFloating, sessionRailPageRequest, sessionRailTurn;
import 'package:snippet/theme.dart';
import 'package:snippet/widgets.dart' show AppIcon;

import 'support/agent_shell_harness.dart' show settle;
import 'support/cap_daemon.dart';
import 'support/edge_audit.dart';

// The whole desktop, with sample sessions, chats, lanes, pull requests and
// tasks, measured page by page: a transcript against its message box, any
// other page against its title, and the side list against its search box.
// Nothing starts left of its edge or ends right of it, and icons sit on
// their words' centre line. Only named exceptions may.

/// What may sit outside a page's edges, and why.
List<EdgeExemption> _exempt(WidgetTester t) => [
      centredExemption,
      EdgeExemption('a centred divider such as the day runs across the page',
          (e) =>
              e.widget is RichText &&
              const {'Today', 'Yesterday'}
                  .contains((e.widget as RichText).text.toPlainText())),
    ];

String _words(Element e) =>
    e.widget is RichText ? (e.widget as RichText).text.toPlainText() : '';

/// Every problem on the screen now, by place.
List<String> _measure(WidgetTester t, String place, double sideRight) {
  final out = <String>[];
  final all = find.byType(MaterialApp);
  // The side list: against its search box.
  final search = find.textContaining('Search or jump', findRichText: true);
  if (search.evaluate().isNotEmpty) {
    final field = find.ancestor(of: search.first, matching: find.byType(DecoratedBox));
    final box = t.getRect(field.evaluate().isEmpty ? search.first : field.first);
    for (final i in edgeAudit(t,
        within: all,
        left: box.left,
        right: box.right,
        exempt: _exempt(t),
        region: (r) =>
            r.left > 44 && r.right <= sideRight + 1 && r.top > box.bottom)) {
      out.add('$place, side list: $i');
    }
  }
  // Each reading pane (a chat, a session, a task, a pull request, a wake),
  // against its own edges.
  for (final pane in find
      .byWidgetPredicate((w) =>
          w is ReaderBox ||
          w is DesktopPrDetailScreen ||
          w is WakeReader ||
          w is ArtifactDocument ||
          w is DeskArtifactsPage ||
          w is SettingsSectionView)
      .evaluate()) {
    final pb = pane.renderObject;
    if (pb is! RenderBox || !pb.hasSize || !pb.attached) continue;
    final pr = pb.localToGlobal(Offset.zero) & pb.size;
    if (pr.width < 200 || pr.right <= sideRight) continue;
    final inPane = find.byElementPredicate((x) => identical(x, pane));
    final composer = find.descendant(of: inPane, matching: find.byType(DeskComposerCard));
    if (composer.evaluate().isNotEmpty) {
      // A transcript: against the message box.
      final box = t.getRect(composer.first);
      for (final i in edgeAudit(t,
          within: inPane,
          left: box.left,
          right: box.right,
          exempt: _exempt(t),
          region: (r) => r.bottom < box.top && r.top > pr.top + 48)) {
        out.add('$place: $i');
      }
      continue;
    }
    // Any other page: against its title, the largest words in it.
    Element? title;
    double size = 0;
    for (final e in find.descendant(of: inPane, matching: find.byType(RichText)).evaluate()) {
      final b = e.renderObject as RenderBox?;
      if (b == null || !b.hasSize || !b.attached) continue;
      final r = b.localToGlobal(Offset.zero) & b.size;
      if (r.top < pr.top + 48) continue;
      var glyph = false;
      e.visitAncestorElements((a) {
        if (a.widget is AppIcon) glyph = true;
        return !glyph;
      });
      if (glyph) continue;
      final s = (e.widget as RichText).text.style?.fontSize ?? 0;
      if (s > size && _words(e).trim().isNotEmpty) {
        size = s;
        title = e;
      }
    }
    if (title == null || size < 13.5) {
      if (pane.widget is! SettingsSectionView) continue;
      // A page of cards, such as settings: against its widest card, which
      // sets the column; nothing should hang out of it.
      Rect? col;
      for (final e in find.descendant(of: inPane, matching: find.byType(DecoratedBox)).evaluate()) {
        final b = e.renderObject;
        if (b is! RenderBox || !b.hasSize || !b.attached) continue;
        final r = b.localToGlobal(Offset.zero) & b.size;
        if (r.top < pr.top + 48 || r.width < pr.width * .5 || r.height > pr.height * .8) continue;
        if (col == null || r.width > col.width) col = r;
      }
      if (col == null) continue;
      final c = col;
      for (final i in edgeAudit(t,
          within: inPane,
          left: c.left,
          right: c.right,
          exempt: _exempt(t),
          region: (r) => r.top > pr.top + 48)) {
        out.add('$place (edge: its cards): $i');
      }
      continue;
    }
    final tr = t.getRect(find.byElementPredicate((x) => x == title));
    for (final i in edgeAudit(t,
        within: inPane,
        left: tr.left,
        right: double.infinity,
        exempt: _exempt(t),
        region: (r) => r.top > tr.bottom)) {
      out.add('$place (edge: "${_words(title).trim()}"): $i');
    }
  }
  return out;
}

/// What to open on each rail page.
final _items = <String, List<String>>{
  // The open ones; the Done and Cancelled tabs are opened on their own.
  // Every state's own page is measured in edge_audit_task_test too.
  'Tasks': [
    for (final t in capTasks)
      if (!const {'done', 'failed', 'cancelled'}.contains(t['status'])) t['title'] as String
  ],
  'Settings': ['Machines', 'Inference profiles', 'Routing', 'Accounts', 'Usage', 'Memory', 'Vault', 'Web search', 'Voice', 'Appearance', 'About Snippet',
    // Opens the Wakes page itself, so it comes last.
    'Wakes'],
  'Wakes': ['tandup', 'CI'],
  'Artifacts': ['Release notes for alpha.19', 'Sidebar layout plan', 'Settings page mock'],
  'Sessions': ['Desktop sidebar polish', 'Review #359: iOS runner and icons'],
};

/// The session's side panel: against its title's left, and as far in
/// from its right.
List<String> _measureRail(WidgetTester t, String place) {
  final bar = find.byType(PanelTitleBar);
  if (bar.evaluate().isEmpty) return ['$place: no side panel'];
  final b = t.getRect(bar.first);
  // The panel's text inset, which its title's words start on.
  final left = b.left + kPanelSide;
  final right = b.right - (left - b.left);
  final panel = find.ancestor(of: bar.first, matching: find.byType(Column)).first;
  return [
    for (final i in edgeAudit(t,
        within: panel,
        left: left,
        right: right,
        exempt: _exempt(t),
        region: (r) => r.left >= b.left - 1 && r.top >= b.top))
      '$place (edge: its title): $i',
  ];
}

/// The file viewer and editor: its bar, words and status line on the
/// bar's 12pt edges.
List<String> _measureFile(WidgetTester t, String place) {
  final v = find.byType(FileViewer);
  if (v.evaluate().isEmpty) return ['$place: no file viewer'];
  final r = t.getRect(v.first);
  return [
    for (final i in edgeAudit(t,
        within: v.first, left: r.left + 12, right: r.right - 12, exempt: _exempt(t)))
      '$place: $i',
  ];
}

void main() {
  for (final (size, scale) in const [
    (Size(1100, 760), 1.0),
    (Size(1440, 900), 1.0),
    (Size(1920, 1080), 1.0),
    (Size(1280, 860), 1.3),
  ]) {
    testWidgets(
        'every desktop page sits on its edges, ${size.width.round()} wide'
        '${scale == 1 ? '' : ', text x$scale'}',
        // With semantics on, as a debug build runs: the tab row's scroll
        // as tabs open must not leave a frame half laid out.
        (t) async {
      SharedPreferences.setMockInitialValues({});
      capFlags
        ..clear()
        ..addAll(['BUSY', 'LANES', 'MIXED', 'NOTES', 'PRS', 'RAIL']);
      await ThemeManager.instance.setName('quiet');
      final daemon = await t.runAsync(() => CapDaemon.start());
      HttpOverrides.global = null;
      final onError = FlutterError.onError;
      FlutterError.onError = (d) {
        if (d.exceptionAsString().contains('audioplayers')) return;
        onError?.call(d);
      };
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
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
      // What the sample data didn't show, so it couldn't be opened.
      final skipped = <String>[];
      try {
        await t.pumpWidget(MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: buildAppTheme(),
            home: const DesktopShell()));
        await settle(t, 10);
        double side() {
          final s = find.textContaining('Search or jump', findRichText: true);
          if (s.evaluate().isEmpty) return 0;
          final f = find.ancestor(of: s.first, matching: find.byType(DecoratedBox));
          return t.getRect(f.evaluate().isEmpty ? s.first : f.first).right + 8;
        }

        double side0() => side();
        Future<void> visit(String place) async {
          final error = t.takeException();
          if (error is FlutterError) {
            problems.add('$place: ${error.toStringDeep().split('\n').where((l) => l.contains('overflowed') || l.contains('creator') || l.contains('←')).take(4).join(' ')}');
          } else if (error != null) {
            problems.add('$place: $error');
          }
          problems.addAll(_measure(t, place, side()));
        }

        await visit('the first page');
        final labels = [
          for (final w in t.widgetList<DeskToolButton>(find.byType(DeskToolButton)))
            w.label
        ];
        for (final label in labels) {
          final f = find.byWidgetPredicate(
              (w) => w is DeskToolButton && w.label == label);
          if (f.evaluate().isEmpty) continue;
          await t.tap(f.first, warnIfMissed: false);
          await settle(t);
          if (label == 'Wakes') await settle(t, 16);
          if (label == 'Tasks' && find.text('All').evaluate().isNotEmpty) {
            await t.tap(find.text('All').last, warnIfMissed: false);
            await settle(t, 2);
          }
          await visit(label);
          // Each item its list holds, opened, in each state it comes in.
          // Open every folded section, so each state's rows are there.
          for (final h in t.widgetList<DeskFoldHeading>(find.byType(DeskFoldHeading)).toList()) {
            if (h.open) continue;
            final f = find.byWidgetPredicate((w) => w is DeskFoldHeading && w.label == h.label);
            if (f.evaluate().isEmpty) continue;
            await t.tap(f.first, warnIfMissed: false);
            await settle(t, 2);
          }
          for (final item in _items[label] ?? const <String>[]) {
            final f = find.textContaining(item, findRichText: true);
            // A long list builds only what shows: scroll the side list.
            for (var i = 0; i < 6 && f.evaluate().isEmpty; i++) {
              final lists = find.byWidgetPredicate((w) => w is Scrollable && w.axis == Axis.vertical);
              final side = lists.evaluate().where((e) {
                final b = e.renderObject;
                return b is RenderBox && b.hasSize && b.localToGlobal(Offset.zero).dx < side0() && b.localToGlobal(Offset.zero).dx > 40;
              }).toList();
              if (side.isEmpty) break;
              final b = side.first.renderObject as RenderBox;
              await t.dragFrom(b.localToGlobal(b.size.center(Offset.zero)), const Offset(0, -300));
              await settle(t, 2);
            }
            if (f.evaluate().isEmpty) {
              skipped.add('$label: $item');
              continue;
            }
            // Not the rail's own button of the same name.
            final off = f.evaluate().where((e) {
              final b = e.renderObject;
              return b is RenderBox && b.hasSize && b.localToGlobal(Offset.zero).dx > 44;
            }).toList();
            if (off.isEmpty) {
              skipped.add('$label: $item');
              continue;
            }
            final b = off.first.renderObject as RenderBox;
            await t.tapAt(b.localToGlobal(b.size.center(Offset.zero)));
            await settle(t);
            await visit('$label, $item');
          }
          if (label == 'Tasks') {
            for (final (tab, item) in const [
              ('Done', 'Move the settings pages'),
              ('Cancelled', 'Export the icons'),
            ]) {
              // The tab on the same row as All, not a state word elsewhere.
              final all = find.text('All');
              final tabs = find.text(tab).evaluate().where((e) =>
                  all.evaluate().isNotEmpty &&
                  (t.getCenter(find.byElementPredicate((x) => x == e)).dy -
                              t.getCenter(all.first).dy)
                          .abs() <
                      4);
              if (tabs.isEmpty) continue;
              await t.tap(find.byElementPredicate((x) => x == tabs.first), warnIfMissed: false);
              await settle(t, 2);
              final f = find.textContaining(item, findRichText: true);
              if (f.evaluate().isEmpty) {
                skipped.add('Tasks, $tab: $item');
                continue;
              }
              await t.tap(f.first, warnIfMissed: false);
              await settle(t);
              await visit('Tasks, $tab, $item');
            }
          }
          await t.sendKeyEvent(LogicalKeyboardKey.escape);
          await settle(t, 2);
        }
        // A busy session with lanes, and its side panel's pages.
        await t.tap(find.byWidgetPredicate((w) => w is DeskToolButton && w.label == 'Sessions').first, warnIfMissed: false);
        await settle(t);
        final s = find.text('Desktop sidebar polish');
        if (s.evaluate().isNotEmpty) {
          await t.tap(s.first, warnIfMissed: false);
          await settle(t);
          await visit('a busy session');
          await t.runAsync(() => setSessionRailCollapsed(false));
          await settle(t);
          if (find.byType(PanelTitleBar).evaluate().isEmpty) {
            sessionRailFloating.value = true;
            await settle(t);
          }
          for (final p in const [
            'overview', 'lanes', 'jobs', 'checkpoints', 'wakes', 'usage',
            'memory', 'changes', 'files',
          ]) {
            sessionRailPageRequest.value = p;
            await settle(t);
            await visit('the session\u2019s $p');
            problems.addAll(_measureRail(t, 'the session\u2019s $p'));
          }
          // A turn's files changed, from its card in the transcript, and
          // one file's change.
          // The card may be scrolled out of the built list, so open its
          // page as the card does, with the same turn.
          final cards = find.byType(TurnChangesCard);
          {
            sessionRailTurn.value = (
              event: cards.evaluate().isNotEmpty
                  ? t.widget<TurnChangesCard>(cards.last).event
                  : capTurnChanges,
              file: null,
            );
            sessionRailPageRequest.value = 'turn';
            await settle(t);
            await visit('files changed');
            problems.addAll(_measureRail(t, 'files changed'));
            final row = find.descendant(
                of: find.ancestor(of: find.byType(PanelTitleBar).first, matching: find.byType(Column)).first,
                matching: find.text('sidebar.dart'));
            if (row.evaluate().isEmpty) {
              skipped.add('a file changed');
            } else {
              await t.tap(row.first, warnIfMissed: false);
              await settle(t, 6);
              await visit('a file changed');
              problems.addAll(_measureRail(t, 'a file changed'));
              // Its note sits under the title, as the other pages' notes
              // do, with Open file beside it.
              final note = find.textContaining('keeps no copy', findRichText: true);
              final bar = t.getRect(find.byType(PanelTitleBar).first);
              if (note.evaluate().isEmpty) {
                skipped.add('a file changed: its note');
              } else {
                final n = t.getRect(note.first);
                if (n.top - bar.bottom > 24) {
                  problems.add('a file changed: its note is ${(n.top - bar.bottom).round()} under the title');
                }
                final open = find.text('Open file');
                if (open.evaluate().isEmpty ||
                    t.getRect(open.first).top > n.bottom + 4) {
                  problems.add('a file changed: Open file is not beside its note');
                }
              }
            }
          }
          // A file from the folder tree, in the file viewer.
          sessionRailPageRequest.value = 'files';
          await settle(t);
          for (final name in const ['pubspec.yaml', 'README.md']) {
            // A narrow window floats the panel, and a file tab closes it.
            sessionRailFloating.value = true;
            sessionRailPageRequest.value = 'files';
            await settle(t);
            final f = find.text(name);
            if (f.evaluate().isEmpty) {
              skipped.add('files: $name');
              continue;
            }
            await t.tap(f.last, warnIfMissed: false);
            await settle(t, 8);
            await visit('the file $name');
            problems.addAll(_measureFile(t, 'the file $name'));
            // Its editor.
            final edit = find.descendant(of: find.byType(FileViewer), matching: find.text('Edit'));
            if (edit.evaluate().isEmpty) {
              skipped.add('edit $name');
              continue;
            }
            await t.tap(edit.first, warnIfMissed: false);
            await settle(t, 6);
            await visit('editing $name');
            problems.addAll(_measureFile(t, 'editing $name'));
            await t.sendKeyEvent(LogicalKeyboardKey.escape);
            await settle(t, 2);
          }
          await t.runAsync(() => setSessionRailCollapsed(true));
          sessionRailFloating.value = false;
        }
      } finally {
        await t.pumpWidget(const SizedBox.shrink());
        await t.pump(const Duration(seconds: 3));
        DaemonClient.wsConnector = null;
        debugDefaultTargetPlatformOverride = null;
        FlutterError.onError = onError;
        t.platformDispatcher.clearTextScaleFactorTestValue();
        await t.runAsync(() => daemon.server.close(force: true));
        t.view.reset();
      }
      expect(skipped, isEmpty, reason: 'the sample data should show every page');
      expect(problems, isEmpty, reason: problems.join('\n'));
    });
  }

  for (final (size, scale) in const [
    (Size(900, 800), 1.0),
    (Size(1440, 900), 1.0),
    (Size(1280, 860), 1.3),
  ]) {
    for (final number in [362, 359]) {
      testWidgets(
          'pull request $number sits on its edges, ${size.width.round()} wide'
          '${scale == 1 ? '' : ', text x$scale'}', (t) async {
        capFlags
          ..clear()
          ..add('PRS');
        final daemon = await t.runAsync(() => CapDaemon.start());
        HttpOverrides.global = null;
        debugDefaultTargetPlatformOverride = TargetPlatform.linux;
        t.platformDispatcher.textScaleFactorTestValue = scale;
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = size;
        try {
          await t.pumpWidget(MaterialApp(
              theme: buildAppTheme(),
              home: DesktopPrDetailScreen(
                client: DaemonClient(daemon!.url, 'tok'),
                session: 'polish',
                number: number,
                status: const GithubStatus(available: true, repo: 'snipextt/snippet-app'),
              )));
          await settle(t, 8);
          expect(t.takeException(), isNull);
          final problems = _measure(t, 'pull request $number', 0);
          expect(problems, isEmpty, reason: problems.join('\n'));
        } finally {
          await t.pumpWidget(const SizedBox.shrink());
          await t.pump(const Duration(seconds: 1));
          debugDefaultTargetPlatformOverride = null;
          t.platformDispatcher.clearTextScaleFactorTestValue();
          await t.runAsync(() => daemon!.server.close(force: true));
          t.view.reset();
        }
      });
    }
  }
}
