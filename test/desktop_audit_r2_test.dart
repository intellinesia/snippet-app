import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/api.dart';
import 'package:snippet/chat/chat_style.dart';
import 'package:snippet/chat/run_head.dart';
import 'package:snippet/glass.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/settings_overlay.dart';
import 'package:snippet/screens/sidebar_tiles.dart';
import 'package:snippet/theme.dart';
import 'package:snippet/widgets.dart';

class _Client extends DaemonClient {
  _Client() : super('http://127.0.0.1:1', 'tok');

  @override
  Future<bool> health({Duration timeout = const Duration(seconds: 2)}) async =>
      false;

  @override
  Future<List<SessionInfo>> sessions({String? folder, int? limit}) async =>
      const [];
}

void _desk(String name, Future<void> Function(WidgetTester) body) {
  testWidgets(name, (t) async {
    SharedPreferences.setMockInitialValues({});
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1440, 900);
    addTearDown(t.view.reset);
    addTearDown(t.platformDispatcher.clearAllTestValues);
    try {
      await body(t);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}

Widget _app(Widget child, {double scale = 1}) => MaterialApp(
      theme: buildAppTheme(),
      home: MediaQuery(
        data: MediaQueryData(
          size: const Size(1440, 900),
          textScaler: TextScaler.linear(scale),
        ),
        child: Scaffold(
            body: Align(alignment: Alignment.topLeft, child: child)),
      ),
    );

/// The text paints whole when its box is no shorter than its laid-out line.
void _expectUnclipped(WidgetTester t, Finder text, Finder box) {
  final line = t.renderObject<RenderParagraph>(text);
  expect(line.didExceedMaxLines, isFalse);
  final textRect = t.getRect(text);
  final boxRect = t.getRect(box);
  expect(textRect.top, greaterThanOrEqualTo(boxRect.top - 0.5));
  expect(textRect.bottom, lessThanOrEqualTo(boxRect.bottom + 0.5));
}

void main() {
  _desk('N1 sidebar section title grows with 200% text', (t) async {
    for (final collapsible in [true, false]) {
      await t.pumpWidget(_app(
        SizedBox(
          width: 240,
          child: SidebarSectionHeader('Agents',
              onToggle: collapsible ? () {} : null),
        ),
        scale: 2,
      ));
      final title = find.text('Agents');
      expect(t.getSize(title).height, greaterThan(24));
      _expectUnclipped(t, title, find.byType(SidebarSectionHeader));
      // The 24px target floor holds at 1x.
      await t.pumpWidget(_app(
        SizedBox(
          width: 240,
          child: SidebarSectionHeader('Agents',
              onToggle: collapsible ? () {} : null),
        ),
      ));
      final target = find.ancestor(
          of: title,
          matching: find.byWidgetPredicate((w) =>
              w is ConstrainedBox && w.constraints.minHeight == 24));
      expect(t.getSize(target.first).height, greaterThanOrEqualTo(24));
      expect(t.takeException(), isNull);
    }
  });

  _desk('m10a agent DM sender line grows with 200% text', (t) async {
    await t.pumpWidget(_app(
      const SizedBox(
        width: 600,
        child: SoftLane(
          agentId: 'mira',
          name: 'Mira',
          time: '3:08 pm',
          child: Text('Hello'),
        ),
      ),
      scale: 2,
    ));
    final name = find.text('Mira');
    final header = find.ancestor(
        of: name,
        matching: find.byWidgetPredicate(
            (w) => w is ConstrainedBox && w.constraints.minHeight == 24));
    expect(header, findsOneWidget);
    expect(t.getSize(name).height, greaterThan(24));
    _expectUnclipped(t, name, header);
    _expectUnclipped(t, find.text('3:08 pm'), header);
    expect(t.takeException(), isNull);
  });

  _desk('m10b settings nav keeps page names on one line at 200% text',
      (t) async {
    t.platformDispatcher.textScaleFactorTestValue = 2;
    late BuildContext ctx;
    await t.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(body: Builder(builder: (c) {
        ctx = c;
        return const SizedBox.expand();
      })),
    ));
    unawaited(showSettings(
      ctx,
      client: _Client(),
      instances: const [],
      active: null,
      onRemove: (_) {},
      page: SettingsPage.general,
    ));
    await t.pumpAndSettle();

    final card = t.getRect(find.byKey(const Key('settings-card')));
    expect(card.height, closeTo(810, 1));
    final list = t.getRect(find.byKey(const Key('settings-list')));
    expect(list.width, closeTo(360, 1));

    final row = find.byKey(const Key('settings-row-models'));
    final label = find.descendant(of: row, matching: find.byType(Text)).first;
    final style = t.widget<Text>(label).style!;
    final oneLine = t
        .renderObject<RenderParagraph>(label)
        .getFullHeightForCaret(const TextPosition(offset: 0));
    expect(t.getSize(label).height, closeTo(oneLine, 1),
        reason: '${t.widget<Text>(label).data} wrapped at ${style.fontSize}');
    expect(t.takeException(), isNull);
  });

  _desk('m5 desktop chat tables leave a full block gap before the next block',
      (t) async {
    late BuildContext context;
    Widget body(bool spaced) => SizedBox(
          width: 600,
          child: Builder(builder: (c) {
            context = c;
            return MarkdownBody(
              data: 'Before\n\n'
                  '| Owner | Wakes |\n'
                  '|---|---|\n'
                  '| Mira | 3 |\n\n'
                  'After',
              extensionSet: spaced ? chatMarkdownExtensions : null,
              styleSheet: chatMarkdownStyle(c, mine: false),
            );
          }),
        );
    await t.pumpWidget(_app(body(true)));
    final spacing = chatMarkdownStyle(context, mine: false).blockSpacing!;
    final table = t.getRect(find.byType(Table));
    final after = t.getRect(find.text('After'));
    // Paragraphs carry 4px padding of their own on desktop (pPadding), so
    // text sits a block gap plus that padding from the table.
    final pad = chatMarkdownStyle(context, mine: false).pPadding!.top;
    expect(after.top - table.bottom, closeTo(spacing * 2 + pad, 0.5));
    final before = t.getRect(find.text('Before'));
    expect(table.top - before.bottom, closeTo(spacing + pad, 0.5));
    expect(table.width, closeTo(600, 0.5));
    expect(t.takeException(), isNull);
  });

  _desk('m6 unwrapped code scrolls to the block edge under a wide fade',
      (t) async {
    final longLine = 'final value = \'${'x' * 240}\';';
    await t.pumpWidget(_app(SizedBox(
      width: 520,
      child: Builder(
        builder: (c) => MarkdownBody(
          data: '```dart\n$longLine\n```',
          styleSheet: chatMarkdownStyle(c, mine: false),
          builders: {'pre': PreBlockBuilder()},
        ),
      ),
    )));
    await t.pump();

    final body = find.byType(MarkdownBody);
    final scrollFinder = find
        .descendant(of: body, matching: find.byType(SingleChildScrollView))
        .first;
    final scroll = t.widget<SingleChildScrollView>(scrollFinder);
    final block = t.getRect(body);
    final view = t.getRect(scrollFinder);
    expect(view.left, closeTo(block.left, 0.5));
    expect(view.right, closeTo(block.right, 0.5));
    expect(scroll.padding, const EdgeInsets.symmetric(horizontal: 10));

    final mask = find.descendant(of: body, matching: find.byType(ShaderMask));
    Shader shaderAt() => t
        .widget<ShaderMask>(mask)
        .shaderCallback(Offset.zero & t.getSize(mask));
    expect(shaderAt(), isA<Shader>());

    final pos = scroll.controller!.position;
    pos.jumpTo(pos.maxScrollExtent / 2);
    await t.pump();
    await t.pump();
    expect(pos.pixels, pos.maxScrollExtent / 2);
    expect(t.takeException(), isNull);
  });

  _desk('m7 transcript top fade ramps only while rows are hidden above',
      (t) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    await t.pumpWidget(_app(SizedBox(
      width: 400,
      height: 300,
      child: ScrolledTopFadeMask(
        child: ListView.builder(
          controller: controller,
          reverse: true,
          itemCount: 60,
          itemBuilder: (_, i) => SizedBox(height: 40, child: Text('row $i')),
        ),
      ),
    )));
    await t.pump();
    double fade() => t.widget<TopFadeMask>(find.byType(TopFadeMask)).fade;

    // Pinned to the newest row with history above: the top edge is softened.
    expect(fade(), 32);

    controller.jumpTo(controller.position.maxScrollExtent);
    await t.pump();
    expect(fade(), 0);

    // Scrolling back down restores the softened edge.
    controller.jumpTo(0);
    await t.pump();
    expect(fade(), 32);
  });
}
