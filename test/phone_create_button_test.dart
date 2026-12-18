import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:snippet/screens/mobile_home/collapsing_root.dart';
import 'package:snippet/screens/new_menu.dart';
import 'package:snippet/theme.dart';

Widget _root({Set<NewKind>? create}) => MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
        body: CollapsingRoot(
          title: 'Agents',
          create: create,
          child: ListView(children: const [SizedBox(height: 40)]),
        ),
      ),
    );

void main() {
  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    testWidgets('tab roots end their bar with the one create button '
        '(${platform.name})', (t) async {
      debugDefaultTargetPlatformOverride = platform;
      try {
        var opened = 0;
        Set<NewKind>? asked;
        phoneCreate.value = (only) {
          opened++;
          asked = only;
        };
        addTearDown(() => phoneCreate.value = null);
        await t.pumpWidget(_root(create: {NewKind.agent, NewKind.group}));
        await t.pump();
        final plus = find.byKey(const ValueKey('phone-create'));
        expect(plus, findsOneWidget);
        final r = t.getRect(plus);
        expect(r.height, greaterThanOrEqualTo(44));
        expect(r.width, greaterThanOrEqualTo(44));
        await t.tap(plus);
        expect(opened, 1);
        expect(asked, {NewKind.agent, NewKind.group});

        // Pushed pages leave it out.
        await t.pumpWidget(_root());
        await t.pump();
        expect(plus, findsNothing);

        // No shell, no button.
        phoneCreate.value = null;
        await t.pumpWidget(_root(create: {NewKind.task}));
        await t.pump();
        expect(plus, findsNothing);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  }
}
