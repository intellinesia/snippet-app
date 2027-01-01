import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/api.dart';
import 'package:snippet/app_popover.dart' show AppPopoverSurface, AppPopoverRowBody;
import 'package:snippet/desk/desk_confirm.dart' show confirmDesk;
import 'package:snippet/desk/desk_palette.dart' show DeskPaletteFrame;
import 'package:snippet/desk/desk_rail.dart' show DeskToolButton;
import 'package:snippet/screens/desktop_shell.dart';
import 'package:snippet/theme.dart';
import 'package:snippet/widgets.dart' show AppIcon;

import 'support/agent_shell_harness.dart' show settle;
import 'support/cap_daemon.dart';
import 'support/edge_audit.dart';

// The desktop's menus, the command palette and a confirm dialog, opened on
// the sample desktop and measured: every word and icon inside the box's
// padding, each row's icon and label on the same lines as the other rows',
// and icons on their label's centre line.

/// Problems in the open popover or dialog, by [place].
List<String> _measureBox(WidgetTester t, String place, Finder box, double pad) {
  final out = <String>[];
  if (box.evaluate().isEmpty) return ['$place: nothing opened'];
  final r = t.getRect(box.first);
  for (final i in edgeAudit(t,
      within: box.first,
      left: r.left + pad,
      right: r.right - pad,
      exempt: [centredExemption])) {
    out.add('$place: $i');
  }
  // Rows line up: one icon line and one label line for the whole menu.
  final icons = <double>{};
  final labels = <double>{};
  for (final e in find
      .descendant(of: box.first, matching: find.byType(AppPopoverRowBody))
      .evaluate()) {
    final row = find.byElementPredicate((x) => x == e);
    final icon = find.descendant(of: row, matching: find.byType(AppIcon));
    final words = find.descendant(of: row, matching: find.byType(RichText));
    if (icon.evaluate().isNotEmpty) icons.add(t.getRect(icon.first).left.roundToDouble());
    if (words.evaluate().isNotEmpty) {
      final label = words.evaluate().firstWhere(
          (w) => (w.widget as RichText).text.toPlainText().trim().isNotEmpty,
          orElse: () => words.evaluate().first);
      labels.add(t.getRect(find.byElementPredicate((x) => x == label)).left.roundToDouble());
    }
  }
  if (icons.length > 1) out.add('$place: row icons start on ${icons.length} lines: $icons');
  if (labels.length > 1) out.add('$place: row labels start on ${labels.length} lines: $labels');
  return out;
}

void main() {
  for (final (size, scale) in const [
    (Size(1440, 900), 1.0),
    (Size(1100, 760), 1.0),
    (Size(1280, 860), 1.3),
  ]) {
    testWidgets(
        'menus, the palette and dialogs sit inside their boxes, '
        '${size.width.round()} wide${scale == 1 ? '' : ', text x$scale'}',
        semanticsEnabled: false, (t) async {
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
      final opened = <String>[];
      try {
        await t.pumpWidget(MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: buildAppTheme(),
            home: const DesktopShell()));
        await settle(t, 10);

        Future<void> close() async {
          await t.sendKeyEvent(LogicalKeyboardKey.escape);
          await settle(t, 2);
        }

        Future<void> rail(String label) async {
          final f = find.byWidgetPredicate(
              (w) => w is DeskToolButton && w.label == label);
          if (f.evaluate().isEmpty) return;
          await t.tap(f.first, warnIfMissed: false);
          await settle(t, label == 'Wakes' ? 16 : 4);
        }

        // Each side-list row's own menu.
        for (final (place, row) in const [
          ('Sessions', 'Desktop sidebar polish'),
          ('Sessions', 'Review #359'),
          ('Agents', 'Alpha.19 launch'),
          ('Agents', 'Docs Writer'),
          ('Tasks', 'Tighten the desktop sidebar rows'),
          ('Wakes', 'Morning standup'),
          ('Artifacts', 'Sidebar layout plan'),
        ]) {
          await rail(place);
          // The side list's row, not the same words in a page.
          final search = find.textContaining('Search or jump', findRichText: true);
          final sideRight = search.evaluate().isEmpty ? size.width : t.getRect(search.first).right + 40;
          final f = find.byElementPredicate((e) {
            if (e.widget is! RichText || !(e.widget as RichText).text.toPlainText().contains(row)) return false;
            final b = e.renderObject;
            if (b is! RenderBox || !b.hasSize || !b.attached) return false;
            final o = b.localToGlobal(Offset.zero);
            return o.dx > 44 && o.dx < sideRight && o.dy > 0 && o.dy < size.height;
          });
          if (f.evaluate().isEmpty) {
            problems.add('no "$row" row to open a menu on');
            continue;
          }
          // The list's row: the leftmost of the matches.
          final at = f.evaluate().map((e) => t.getRect(find.byElementPredicate((x) => x == e))).toList()
            ..sort((a, b) => a.left.compareTo(b.left));
          await t.tapAt(at.first.center, buttons: kSecondaryButton);
          await settle(t, 2);
          final box = find.byType(AppPopoverSurface);
          if (box.evaluate().isNotEmpty) opened.add('menu of $row');
          problems.addAll(_measureBox(t, 'menu of $row', box, 6));
          await close();
        }

        // The command palette.
        await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await t.sendKeyEvent(LogicalKeyboardKey.keyK);
        await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await settle(t, 3);
        final palette = find.byType(DeskPaletteFrame);
        if (palette.evaluate().isNotEmpty) opened.add('palette');
        problems.addAll(_measureBox(t, 'the palette', palette, 8));
        await close();

        // A confirm dialog.
        final ctx = t.element(find.byType(DesktopShell));
        // ignore: unawaited_futures
        confirmDesk(ctx,
            title: 'Archive Desktop sidebar polish?',
            body: 'Its worktree stays on disk, and you can bring it back from '
                'Archived sessions.',
            keep: 'Keep it',
            act: 'Archive');
        await settle(t, 3);
        final dialog = find.byKey(const ValueKey('desk-confirm'));
        if (dialog.evaluate().isNotEmpty) opened.add('confirm');
        problems.addAll(_measureBox(t, 'the confirm dialog', dialog, 22));
        await close();
      } finally {
        await t.pumpWidget(const SizedBox.shrink());
        await t.pump(const Duration(seconds: 31));
        FlutterError.onError = onError;
        debugDefaultTargetPlatformOverride = null;
        DaemonClient.wsConnector = null;
        t.platformDispatcher.clearTextScaleFactorTestValue();
        await t.runAsync(() => daemon.server.close(force: true));
        t.view.reset();
      }
      expect(opened, hasLength(9));
      expect(problems, isEmpty, reason: problems.join('\n'));
    });
  }
}
