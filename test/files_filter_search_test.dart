import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:snippet/api.dart';
import 'package:snippet/mobile_kit.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/files.dart';
import 'package:snippet/widgets.dart';

class _Client extends DaemonClient {
  _Client() : super('https://daemon.invalid', 'test-token');

  @override
  Future<FsListing> fs(String? path) async => FsListing.fromJson({
        'path': '/root',
        'parent': null,
        'entries': [
          {'name': 'notes.txt', 'path': '/root/notes.txt', 'is_dir': false},
          {'name': 'main.dart', 'path': '/root/main.dart', 'is_dir': false},
        ],
      });
}

// The phone folder filter is on the page from the start: it uses the shared
// search input, never takes focus by itself, clears, and misses quietly.
void main() {
  for (final p in [TargetPlatform.iOS, TargetPlatform.android]) {
    testWidgets('phone Files filter on ${p.name}', (t) async {
      debugDefaultTargetPlatformOverride = p;
      t.view.physicalSize = const Size(393, 852);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      try {
        await t.pumpWidget(MaterialApp(
            home: FileExplorer(client: _Client(), start: '/root')));
        await t.pumpAndSettle();

        final input = find.byKey(const ValueKey('mk-search-input'));
        expect(find.byType(MkSearchInput), findsOneWidget);
        expect(t.getSize(find.byType(MkSearchInput)).height,
            p == TargetPlatform.android ? 48 : 44);
        expect(FocusManager.instance.primaryFocus?.context?.widget,
            isNot(isA<EditableText>()));
        expect(find.byKey(const ValueKey('mk-search-clear')), findsNothing);

        await t.enterText(input, 'notes');
        await t.pumpAndSettle();
        expect(find.byKey(const ValueKey('mk-search-clear')), findsOneWidget);
        expect(find.text('notes.txt'), findsOneWidget);
        expect(find.text('main.dart'), findsNothing);

        await t.enterText(input, 'zzz');
        await t.pumpAndSettle();
        expect(find.text('No results for \u201czzz\u201d'), findsOneWidget);
        expect(find.byType(EmptyState), findsNothing);

        await t.tap(find.byKey(const ValueKey('mk-search-clear')));
        await t.pumpAndSettle();
        expect(t.widget<TextField>(input).controller!.text, isEmpty);
        expect(find.byKey(const ValueKey('mk-search-no-results')), findsNothing);
        expect(find.text('main.dart'), findsOneWidget);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  }
}
