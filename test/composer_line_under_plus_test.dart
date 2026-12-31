import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/composer/desk_plus_menu.dart';
import 'package:snippet/composer/desktop_composer.dart';
import 'package:snippet/theme.dart';
import 'package:snippet/widgets.dart' show AppIcon;

// The line under the composer (computer, folder, Offline) starts under the
// +: its first letter on the plus glyph's visible left edge, at every text
// size and width, with the model picker still at the right end. It leaves
// the transcript's shared text line on purpose.
void main() {
  for (final (scale, width) in [(1.0, 900.0), (1.0, 420.0), (1.3, 900.0)]) {
    testWidgets('the place line starts under the + ($scale, $width)',
        (t) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      await t.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        home: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(scale)),
          child: Scaffold(
            body: Center(
              child: SizedBox(
                width: width,
                child: DeskComposerMeta(
                  machine: 'personal',
                  project: 'lead',
                  online: false,
                  child: DeskComposerCard(
                    attach: DeskRoundPlus(onTap: () {}),
                    field: const TextField(),
                    action: const SizedBox(width: 30, height: 30),
                    model: (compact) => const SizedBox(
                        key: ValueKey('model'), width: 80, height: 22),
                  ),
                ),
              ),
            ),
          ),
        ),
      ));
      await t.pump();
      final plus = t.getRect(find.byWidgetPredicate(
          (w) => w is AppIcon && w.name == 'plus'));
      final glyph = plus.left + plus.width * 40 / 256;
      final words =
          t.getTopLeft(find.textContaining('personal', findRichText: true));
      expect(words.dx, closeTo(glyph, 0.75));
      expect(find.textContaining('Offline', findRichText: true), findsOneWidget);
      final card = t.getRect(find.byKey(const ValueKey('desk-composer')));
      expect(t.getRect(find.byKey(const ValueKey('model'))).right,
          closeTo(card.right, 0.5));
      debugDefaultTargetPlatformOverride = null;
    });
  }
}
