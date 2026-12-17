import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/screens/mobile_home/everyone_switcher.dart';
import 'package:snippet/theme.dart';
import 'package:snippet/widgets.dart';

// The Quiet Home search sheet: opened on purpose, so it focuses; clear shows
// with text; a miss is one quiet line, never an illustrated empty state.
void main() {
  for (final p in [TargetPlatform.iOS, TargetPlatform.android]) {
    testWidgets('switcher search on ${p.name}', (t) async {
      debugDefaultTargetPlatformOverride = p;
      try {
        await t.pumpWidget(MaterialApp(
          theme: buildAppTheme(),
          home: Scaffold(
            body: EveryoneSwitcher(
              agents: const [],
              groups: const [],
              sessions: const [],
              onOpenAgent: (_) {},
              onOpenGroup: (_) {},
              onOpenSession: (_) {},
            ),
          ),
        ));
        await t.pump();
        final input = find.byKey(const ValueKey('mk-search-input'));
        final focused = FocusManager.instance.primaryFocus?.context;
        expect(focused, isNotNull);
        expect(
            find.descendant(of: input, matching: find.byWidget(focused!.widget)),
            findsOneWidget);

        expect(find.byKey(const ValueKey('mk-search-clear')), findsNothing);
        await t.enterText(input, 'zzz');
        await t.pump();
        expect(find.byKey(const ValueKey('mk-search-clear')), findsOneWidget);
        expect(find.text('No results for \u201czzz\u201d'), findsOneWidget);
        expect(find.byType(EmptyState), findsNothing);
        expect(find.byType(EmptyMochi), findsNothing);

        await t.tap(find.byKey(const ValueKey('mk-search-clear')));
        await t.pump();
        expect(t.widget<TextField>(input).controller!.text, isEmpty);
        expect(find.byKey(const ValueKey('mk-search-clear')), findsNothing);
        expect(find.byKey(const ValueKey('mk-search-no-results')), findsNothing);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  }
}
