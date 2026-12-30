import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/api.dart';
import 'package:snippet/desk_tokens.dart';
import 'package:snippet/github_models.dart';
import 'package:snippet/highlight.dart';
import 'package:snippet/screens/pull_request_detail.dart';
import 'package:snippet/theme.dart';

double _ratio(Color a, Color b) {
  final x = a.computeLuminance(), y = b.computeLuminance();
  return x > y ? (x + .05) / (y + .05) : (y + .05) / (x + .05);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final platform in [TargetPlatform.android, TargetPlatform.macOS]) {
    for (final id in ['quiet', 'quiet-light']) {
      test('$id code colours clear 4.5:1 on ${platform.name}', () async {
        debugDefaultTargetPlatformOverride = platform;
        SharedPreferences.setMockInitialValues({});
        await ThemeManager.instance.setName(id);
        addTearDown(() async {
          await ThemeManager.instance.setName('quiet');
          debugDefaultTargetPlatformOverride = null;
        });
        final surfaces = {
          'page': AppColors.bg,
          'surface1': AppColors.surface1,
          'surface2': AppColors.surface2,
          if (platform != TargetPlatform.android)
            for (final (name, tint) in [
              ('your bubble', AppColors.tint3),
              ('agent bubble', AppColors.tint1),
            ])
              name: Color.alphaBlend(
                  tint, Color.alphaBlend(AppColors.canvas, AppColors.bg)),
          'preview': Desk.yourFill,
          // On a Mac the card's fill is a see-through wash over the chat's
          // pane, so measure what it shows.
          'card': Color.alphaBlend(Desk.cardFill, AppColors.surface1),
          // Only the phone's approval sheet puts code on this one.
          if (platform == TargetPlatform.android)
            'approval': AppColors.surface3,
          'added': Color.alphaBlend(AppColors.diffAddBg, AppColors.canvas),
          'removed': Color.alphaBlend(AppColors.diffDelBg, AppColors.canvas),
        };
        for (final e in resolveHighlightTheme().entries) {
          final c = e.value.color;
          if (c == null) continue;
          for (final bg in surfaces.entries) {
            expect(_ratio(c, bg.value), greaterThanOrEqualTo(4.5),
                reason: '${e.key} on ${bg.key}');
          }
        }
      });
    }
  }

  testWidgets('a phone diff takes its colours again when the theme changes',
      (t) async {
    SharedPreferences.setMockInitialValues({});
    addTearDown(() => ThemeManager.instance.setName('quiet'));
    Future<Color?> shown(String id) async {
      await t.runAsync(() => ThemeManager.instance.setName(id));
      await t.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        themeAnimationDuration: Duration.zero,
        home: Scaffold(
          body: CustomScrollView(slivers: [
            PrFileDiff(
              file: const PrFile(
                  path: 'a.txt', additions: 1, deletions: 0, changeType: 'M'),
              lines: const [DiffLine(DiffKind.add, 'hello there', newLine: 1)],
              threads: const [],
              pending: const [],
              viewed: false,
              onViewed: null,
              canComment: false,
              client: DaemonClient('https://daemon.invalid', 't'),
              session: 's',
              number: 1,
              onPendingChanged: () {},
              onThreadsChanged: () async {},
            ),
          ]),
        ),
      ));
      await t.pump(const Duration(milliseconds: 400));
      final text = t.widget<RichText>(
          find.textContaining('hello there', findRichText: true).first);
      Color? color;
      text.text.visitChildren((span) {
        if (span is TextSpan && (span.text ?? '').contains('hello')) {
          color = span.style?.color;
        }
        return true;
      });
      expect(color, AppColors.fg1);
      return color;
    }

    expect(await shown('quiet'), isNot(await shown('quiet-light')));
  });
}
