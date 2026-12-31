import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/desk/prs/pr_checks_ring.dart';
import 'package:snippet/github_models.dart';

PrCheck _c(String name, String conclusion, {String status = 'COMPLETED'}) =>
    PrCheck.fromJson({'name': name, 'conclusion': conclusion, 'status': status});

void main() {
  test('only a failure is said in words, and it is named', () {
    expect(prChecksWords([_c('test', 'SUCCESS')]), isNull);
    expect(prChecksWords([_c('test', '', status: 'IN_PROGRESS')]), isNull);
    expect(prChecksWords([_c('test', 'FAILURE'), _c('a', 'SUCCESS')]),
        'test failed');
    expect(prChecksWords([_c('test', 'FAILURE'), _c('build', 'FAILURE')]),
        'test and build failed');
    expect(
        prChecksWords([
          _c('a', 'FAILURE'),
          _c('b', 'FAILURE'),
          _c('c', 'FAILURE'),
        ]),
        '3 checks failed');
  });

  test('the ring reads its state aloud, not by colour alone', () {
    expect(prChecksLabel(const []), 'No checks');
    expect(prChecksLabel([_c('a', 'SUCCESS'), _c('b', 'SUCCESS')]),
        'All 2 checks passed');
    expect(
        prChecksLabel([_c('a', 'SUCCESS'), _c('b', '', status: 'IN_PROGRESS')]),
        '1 of 2 checks running');
    expect(prChecksLabel([_c('a', 'SUCCESS'), _c('test', 'FAILURE')]),
        '1 of 2 checks failed: test failed');
  });

  testWidgets('running checks turn, and hold still with reduced motion',
      (t) async {
    final running = [_c('a', '', status: 'IN_PROGRESS')];
    await t.pumpWidget(MaterialApp(
        home: PrChecksRing(checks: running, size: 30)));
    expect(t.hasRunningAnimations, isTrue);
    await t.pumpWidget(MaterialApp(
        home: MediaQuery(
            data: const MediaQueryData(disableAnimations: true),
            child: PrChecksRing(checks: running, size: 30))));
    await t.pump();
    expect(t.hasRunningAnimations, isFalse);
    await t.pumpWidget(MaterialApp(
        home: PrChecksRing(checks: [_c('a', 'SUCCESS')], size: 30)));
    await t.pump();
    expect(t.hasRunningAnimations, isFalse);
  });
}
