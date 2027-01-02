import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/dialog_widgets.dart' show trackPointer;
import 'package:snippet/menu_widgets.dart';
import 'package:snippet/api.dart';
import 'package:snippet/name_value_line.dart';
import 'package:snippet/screens/limit_card.dart';
import 'package:snippet/theme.dart';

// A menu row with a name and a quieter value after it, as an inference
// profile and its model: the name always shows in full, the value gives way
// and is shortened, and nothing runs past the menu's edge, at any text size.

const _longModel =
    'accounts/fireworks/models/deepseek-v4p1-flash-128k-instruct-preview';
const _longName = 'fireworks-deepseek-flash-preview-for-long-context';

void main() {
  test('a long value shortens to its last part, then in the middle', () {
    bool under(int n, String s) => s.length <= n;
    expect(fitTextTo('gpt-6-luna', (s) => under(40, s)), 'gpt-6-luna');
    expect(fitTextTo(_longModel, (s) => under(48, s)),
        '…/deepseek-v4p1-flash-128k-instruct-preview');
    final cut = fitTextTo(_longModel, (s) => under(20, s));
    expect(cut.length, 20);
    expect(cut, startsWith('deepseek-'));
    expect(cut, endsWith('-preview'));
    expect(cut, contains('…'));
    expect(fitTextTo(_longModel, (s) => under(1, s)), '');
  });

  for (final scale in const [1.0, 1.5, 2.0]) {
    for (final (what, name, model) in const [
      ('a long model', 'helium-api', _longModel),
      ('a long name', _longName, 'gpt-6-luna'),
      ('both long', _longName, _longModel),
    ]) {
      testWidgets('the profile menu with $what, text x$scale', (t) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
        trackPointer();
        t.view.physicalSize = const Size(1400, 900);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);
        await t.pumpWidget(MaterialApp(
          theme: buildAppTheme(),
          builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(scale)),
              child: child!),
          home: Scaffold(
            body: Center(
              child: Builder(
                builder: (c) => TextButton(
                  onPressed: () => showAppMenu<String>(c, anchor: c, items: [
                    appMenuHeading<String>('Inference profile'),
                    profileMenuRow<String>(
                        value: 'a',
                        name: 'chatgpt',
                        provider: 'openai',
                        model: 'o9-mini'),
                    profileMenuRow<String>(
                        value: 'b',
                        name: name,
                        provider: 'fireworks',
                        model: model,
                        selected: true),
                  ]),
                  child: const Text('Model'),
                ),
              ),
            ),
          ),
        ));
        await t.tap(find.text('Model'));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);

        // The name is there in full, or as much as the row can hold when
        // the name alone is longer than the menu.
        final label = t.renderObject<RenderParagraph>(find.text(name));
        final menu = t.getRect(find.text('chatgpt').first);
        final fit = t
            .renderObjectList<RenderFitText>(find.byType(FitText))
            .firstWhere((r) =>
                r.shownText.isEmpty ||
                model.contains(r.shownText.split('…').last));
        final whole = label.getMaxIntrinsicWidth(double.infinity) <=
            label.size.width + 0.5;
        final line = label.parent is RenderNameValueLine
            ? label.parent! as RenderNameValueLine
            : t
                .renderObjectList<RenderNameValueLine>(
                    find.byType(NameValueLine))
                .last;
        // The name shows whole; only a name wider than the menu itself is
        // cut, and then the model steps aside for it.
        if (!whole) expect(line.showsValue, isFalse);
        if (name != _longName) expect(whole, isTrue);
        // Whatever of the model shows, it's inside the row, left of the
        // check, and right of the name.
        if (fit.shownText.isNotEmpty && line.showsValue) {
          final box = fit.localToGlobal(Offset.zero) & fit.size;
          final nameBox = label.localToGlobal(Offset.zero) & label.size;
          expect(box.left, greaterThanOrEqualTo(nameBox.right + 4));
          final check = t.getRect(find.byWidgetPredicate((w) =>
              w.runtimeType.toString() == 'AppIcon' &&
              (w as dynamic).name == 'check'));
          expect(box.right, lessThanOrEqualTo(check.left));
          if (model == _longModel) expect(fit.isCut, isTrue);
        }
        expect(menu.left, greaterThan(0));
        await t.tapAt(const Offset(5, 5));
        await t.pumpAndSettle();
        debugDefaultTargetPlatformOverride = null;
      });
    }
  }

  // The usage limit card's Switch profile menu names each profile; a long
  // name is cut with an ellipsis in its row, on the card and in the menu.
  for (final desk in const [true, false]) {
    for (final scale in const [1.0, 2.0]) {
      testWidgets(
          'the limit card with long profile names, '
          '${desk ? 'desktop' : 'phone'}, text x$scale', (t) async {
        debugDefaultTargetPlatformOverride =
            desk ? TargetPlatform.macOS : TargetPlatform.android;
        trackPointer();
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = const Size(420, 800);
        addTearDown(t.view.reset);
        await t.pumpWidget(MaterialApp(
          theme: buildAppTheme(),
          builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(scale)),
              child: child!),
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(16),
              child: LimitCard(
                  client: DaemonClient('https://x.invalid', 't'),
                  session: 's',
                  profile: _longName,
                  resetsAt:
                      DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
                  options: const [_longModel, _longName, 'opus'],
                  settled: false),
            ),
          ),
        ));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
        final open = find.textContaining('Switch');
        expect(open, findsWidgets);
        await t.tap(open.last);
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
        expect(find.text('opus'), findsWidgets);
        await t.pumpWidget(const SizedBox());
        debugDefaultTargetPlatformOverride = null;
      });
    }
  }
}
