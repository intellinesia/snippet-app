import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:snippet/api.dart';
import 'package:snippet/github_models.dart';
import 'package:snippet/screens/pull_request_detail.dart';
import 'package:snippet/theme.dart';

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

    await pickRebase();
    await t.tap(find.text('Update with rebase').last);
    await t.pumpAndSettle();
    expect(client.ran, ['update_rebase']);
    await t.pump(const Duration(seconds: 10));
    debugDefaultTargetPlatformOverride = null;
  });
}
