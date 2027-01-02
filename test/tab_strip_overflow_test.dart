import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/api.dart';
import 'package:snippet/screens/shell_models.dart';
import 'package:snippet/screens/shell_window_bar.dart';
import 'package:snippet/theme.dart';

// A tab never has less room than its mark and its close need: not while it
// closes, not with a long name, and not at a larger text size. Closing the
// tab in front, several at once, or all but one overflows nothing, in a wide
// window and a narrow one.

const _long = 'Diagnose Hunter wake in Lead composer and everything it touched';

void main() {
  final client = DaemonClient('https://daemon.invalid', 't');
  List<ShellTab> make() => [
        ShellTab.session(
            client: client, instanceUrl: '', sessionId: 's0', title: _long),
        ShellTab.session(
            client: client, instanceUrl: '', sessionId: 's1', title: 'Duke'),
        ShellTab.file(
            client: client,
            instanceUrl: '',
            filePath: '/w/a_rather_long_file_name_for_a_tab.dart',
            title: 'a_rather_long_file_name_for_a_tab.dart'),
        ShellTab.session(
            client: client,
            instanceUrl: '',
            sessionId: 's3',
            title: 'Measure and reduce Cadence startup time on cold launch'),
        ShellTab.session(
            client: client, instanceUrl: '', sessionId: 's4', title: 'Acra'),
        ShellTab.session(
            client: client, instanceUrl: '', sessionId: 's5', title: _long),
      ];

  for (final scale in const [1.0, 1.5, 2.0]) {
    for (final width in const [1400.0, 480.0]) {
      for (final (how, close)
          in <(String, List<ShellTab> Function(List<ShellTab>, ShellTab))>[
        (
          'the tab in front',
          (tabs, front) => [
                for (final t in tabs)
                  if (t != front) t
              ]
        ),
        ('several at once', (tabs, front) => [tabs[1], tabs[4]]),
        ('all but one', (tabs, front) => [front]),
      ]) {
        testWidgets(
            'closing $how overflows nothing, ${width.round()} wide, '
            'text x$scale', (t) async {
          debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
          t.view.devicePixelRatio = 1;
          t.view.physicalSize = Size(width, 300);
          addTearDown(t.view.reset);
          var tabs = make();
          final front = tabs[0];
          late StateSetter set;
          await t.pumpWidget(MaterialApp(
            theme: buildAppTheme(),
            builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: TextScaler.linear(scale)),
                child: child!),
            home: Scaffold(
              body: Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                  width: width,
                  height: 36 * scale,
                  child: StatefulBuilder(builder: (context, setState) {
                    set = setState;
                    return MainTabsStrip(
                      tabs: tabs,
                      activeTab: tabs.contains(front) ? front : tabs.first,
                      // Every session tab shows a mark, so each has one to fit.
                      statusForTab: (x) =>
                          x.sessionId == null ? null : 'running',
                      canCloseTab: (_) => true,
                      onActivateTab: (_) {},
                      onCloseTab: (_) {},
                      onNewSession: () {},
                      chipKeyFor: (_) => GlobalKey(),
                    );
                  }),
                ),
              ),
            ),
          ));
          await t.pump(const Duration(milliseconds: 500));
          expect(t.takeException(), isNull);
          set(() => tabs = close(tabs, front));
          // Every frame of the closing, not just the end.
          for (var i = 0; i < 30; i++) {
            await t.pump(const Duration(milliseconds: 16));
            final e = t.takeException();
            expect(e, isNull, reason: 'frame $i: $e');
          }
          await t.pump(const Duration(seconds: 1));
          expect(t.takeException(), isNull);
          await t.pumpWidget(const SizedBox());
          debugDefaultTargetPlatformOverride = null;
        });
      }
    }
  }
}
