import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/chat/agent_cluster.dart';
import 'package:snippet/screens/artifact_placeholder.dart';
import 'package:snippet/theme.dart';

void main() {
  for (final scale in [1.0, 2.0]) {
    testWidgets('counts and file types are readable on small marks at $scale',
        (t) async {
      await t.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        builder: (c, child) => MediaQuery(
            data: MediaQuery.of(c)
                .copyWith(textScaler: TextScaler.linear(scale)),
            child: child!),
        home: Wrap(children: [
          for (final size in [22.0, 28.0, 30.0, 40.0, 64.0])
            for (final n in [4, 128])
              AgentCluster(ids: const ['a', 'b'], size: size, count: n),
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
      expect(seen, greaterThan(15));
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
  }
}
