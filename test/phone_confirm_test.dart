import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:snippet/api.dart';
import 'package:snippet/github_models.dart';
import 'package:snippet/screens/pull_request_detail.dart';
import 'package:snippet/theme.dart';
import 'package:snippet/widgets.dart';

class _Client extends DaemonClient {
  _Client() : super('https://daemon.invalid', 't');
  final ran = <String>[];
  @override
  Future<void> prState(String session, int number, String action) async =>
      ran.add(action);
}

PrDetail _pr(String head) => PrDetail.fromJson({
      'number': 7,
      'title': 'Fix',
      'state': 'OPEN',
      'headRefName': 'topic',
      'baseRefName': 'main',
      'mergeStateStatus': 'BEHIND',
      'headRefOid': head,
    });

void main() {
  testWidgets('a phone updates a branch only once it is named and confirmed',
      (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final client = _Client();
    final pr = ValueNotifier(_pr('one'));
    await t.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
        body: SingleChildScrollView(
          child: ValueListenableBuilder(
            valueListenable: pr,
            builder: (_, value, __) => PrMergeBox(
              client: client,
              session: 's',
              pr: value,
              status: const GithubStatus(available: true, repo: 'o/r'),
              onDone: () async {},
            ),
          ),
        ),
      ),
    ));

    Future<void> pickRebase() async {
      await t.tap(find.text('Update branch'));
      await t.pumpAndSettle();
      await t.tap(find.text('Update with rebase'));
      await t.pumpAndSettle();
    }

    await pickRebase();
    expect(client.ran, isEmpty);
    expect(find.textContaining('Rebases topic onto main.'), findsOneWidget);
    await t.tap(find.text('Cancel'));
    await t.pumpAndSettle();
    expect(client.ran, isEmpty);

    await pickRebase();
    pr.value = _pr('two');
    await t.pump();
    await t.tap(find.text('Update with rebase').last);
    await t.pumpAndSettle();
    expect(client.ran, isEmpty);
    // The toast that says the pull request changed sits over the top of
    // this bare page, where the Update branch button now is; let it go.
    expect(find.textContaining('This pull request changed'), findsOneWidget);
    await t.pump(const Duration(seconds: 6));
    await t.pumpAndSettle();

    await pickRebase();
    await t.tap(find.text('Update with rebase').last);
    await t.pumpAndSettle();
    expect(client.ran, ['update_rebase']);
    await t.pump(const Duration(seconds: 10));
    debugDefaultTargetPlatformOverride = null;
  });

  for (final methods in [
    ['squash', 'merge'],
    ['squash'],
  ]) {
    testWidgets('a phone merge button with ${methods.length} methods is 48 high',
        (t) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      await t.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        home: Scaffold(
          body: SingleChildScrollView(
            child: PrMergeBox(
              client: _Client(),
              session: 's',
              pr: PrDetail.fromJson({
                'number': 7,
                'title': 'Fix',
                'state': 'OPEN',
                'headRefName': 'topic',
                'baseRefName': 'main',
                'mergeStateStatus': 'CLEAN',
                'mergeable': 'MERGEABLE',
                'headRefOid': 'one',
              }),
              status: GithubStatus(
                  available: true, repo: 'o/r', mergeMethods: methods.toSet()),
              onDone: () async {},
            ),
          ),
        ),
      ));
      final main = find
          .ancestor(
              of: find.textContaining(RegExp('^(Squash and|Create a)')),
              matching: find.byType(InkWell))
          .first;
      expect(t.getSize(main).height, greaterThanOrEqualTo(48));
      if (methods.length > 1) {
        final more = find
            .ancestor(
                of: find.byWidgetPredicate(
                    (w) => w is AppIcon && w.name == 'chevron-down'),
                matching: find.byType(InkWell))
            .first;
        expect(t.getSize(more).width, greaterThanOrEqualTo(48));
        expect(t.getSize(more).height, greaterThanOrEqualTo(48));
        await t.tap(more);
        await t.pumpAndSettle();
        expect(find.text('Merge method'), findsOneWidget);
        expect(find.text('topic → main'), findsOneWidget);
      }
      debugDefaultTargetPlatformOverride = null;
    });
  }
}
