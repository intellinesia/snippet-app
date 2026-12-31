import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/chat/agent_cluster.dart';
import 'package:snippet/mobile_kit/cards.dart';
import 'package:snippet/screens/artifact_placeholder.dart';
import 'package:snippet/theme.dart';

void main() {
  for (final scale in [1.0, 2.0]) {
    testWidgets('file types are readable on small marks at $scale',
        (t) async {
      await t.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        builder: (c, child) => MediaQuery(
            data: MediaQuery.of(c)
                .copyWith(textScaler: TextScaler.linear(scale)),
            child: child!),
        home: Wrap(children: [
          for (final width in [28.0, 40.0, 44.0, 72.0])
            for (final name in ['a.pdf', 'a.html', 'a.xyz', 'a.pages', 'a'])
              ArtifactPlaceholder(kind: 'file', name: name, width: width),
        ]),
      ));
      expect(t.takeException(), isNull);
      var seen = 0;
      for (final e in find.byType(Text).evaluate()) {
        final text = find.descendant(
            of: find.byWidget(e.widget), matching: find.byType(RichText));
        final p = t.renderObject<RenderParagraph>(text);
        final box = MatrixUtils.transformRect(
            p.getTransformTo(null), Offset.zero & p.size);
        final drawn = p.textScaler.scale(p.text.style!.fontSize!) *
            box.width /
            p.size.width;
        expect(drawn, greaterThanOrEqualTo(kDeskSmallest - 0.01),
            reason: p.text.toPlainText());
        seen++;
      }
      expect(seen, greaterThan(10));
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
  }

  testWidgets('a desktop group face is uncovered and still says its count',
      (t) async {
    final semantics = t.ensureSemantics();
    await t.pumpWidget(const MaterialApp(
        home: Center(child: AgentCluster(ids: ['a', 'b'], size: 64, count: 4))));
    expect(find.text('4'), findsNothing);
    expect(find.bySemanticsLabel('Group, 4 members'), findsOneWidget);
    semantics.dispose();
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  for (final scale in [1.0, 2.0]) {
    testWidgets('phone counts are readable at $scale', (t) async {
      await t.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        builder: (c, child) => MediaQuery(
            data: MediaQuery.of(c)
                .copyWith(textScaler: TextScaler.linear(scale)),
            child: child!),
        home: Center(
            child: Wrap(children: [
          for (final n in [3, 12, 120]) ...[
            AgentCluster(ids: const ['a', 'b'], size: 40, count: n),
            AgentCluster(ids: const ['a', 'b'], size: 28, count: n),
            MkUnreadBadge(count: n),
          ],
        ])),
      ));
      expect(t.takeException(), isNull);
      final texts = find.byType(RichText).evaluate();
      expect(texts, hasLength(6));
      for (final e in texts) {
        final p = e.renderObject! as RenderParagraph;
        final box = MatrixUtils.transformRect(
            p.getTransformTo(null), Offset.zero & p.size);
        expect(
            p.textScaler.scale(p.text.style!.fontSize!) *
                box.width /
                p.size.width,
            greaterThanOrEqualTo(11.99),
            reason: p.text.toPlainText());
      }
    }, variant: const TargetPlatformVariant(
        {TargetPlatform.android, TargetPlatform.iOS}));
  }
}
