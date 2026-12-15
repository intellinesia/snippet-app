import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/ambient_loop.dart';

List<double> _bottoms(WidgetTester tester) => tester
    .widgetList<Positioned>(find.descendant(
        of: find.byType(_TestDots), matching: find.byType(Positioned)))
    .map((p) => p.bottom!)
    .toList();

class _TestDots extends StatefulWidget {
  const _TestDots();

  @override
  State<_TestDots> createState() => _TestDotsState();
}

class _TestDotsState extends State<_TestDots> {
  final _c = AmbientLoop(const Duration(milliseconds: 1200));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _c.bind(context);
    _c.start();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _c,
        builder: (_, __) => SizedBox(
          width: 20,
          height: 10,
          child: Stack(children: [
            for (var i = 0; i < 3; i++)
              Positioned(
                left: i * 6,
                bottom: 2 + 4 * ((_c.value - i * .16) % 1).abs(),
                child: const SizedBox(width: 3, height: 3),
              ),
          ]),
        ),
      );
}

void main() {
  testWidgets('clock-driven animation advances without vsync frames',
      (tester) async {
    await tester
        .pumpWidget(const MaterialApp(home: Center(child: _TestDots())));
    await tester.pump();
    expect(AmbientClock.instance.isRunning, isTrue);
    expect(tester.binding.hasScheduledFrame, isFalse);

    final before = _bottoms(tester);
    await tester.pump(const Duration(milliseconds: 30));
    expect(tester.binding.hasScheduledFrame, isFalse);
    // Crosses one tick; pump draws the frame it asked for and no more.
    await tester.pump(const Duration(milliseconds: 40));
    expect(tester.binding.hasScheduledFrame, isFalse);
    expect(_bottoms(tester), isNot(equals(before)));

    await tester.pumpWidget(const SizedBox());
    expect(AmbientClock.instance.isRunning, isFalse);
  });

  testWidgets('a frame drawn for something else carries the tick early',
      (tester) async {
    await tester
        .pumpWidget(const MaterialApp(home: Center(child: _TestDots())));
    await tester.pump();
    final before = _bottoms(tester);
    // 40 ms is short of the 50 ms timer, past the 60% ride threshold.
    tester.binding.scheduleFrame();
    await tester.pump(const Duration(milliseconds: 40));
    expect(_bottoms(tester), isNot(equals(before)));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('TickerMode disabled stops updates', (tester) async {
    final enabled = ValueNotifier(true);
    addTearDown(enabled.dispose);
    await tester.pumpWidget(MaterialApp(
      home: ValueListenableBuilder<bool>(
        valueListenable: enabled,
        builder: (_, on, __) =>
            TickerMode(enabled: on, child: const Center(child: _TestDots())),
      ),
    ));
    expect(AmbientClock.instance.isRunning, isTrue);

    enabled.value = false;
    await tester.pump();
    expect(AmbientClock.instance.isRunning, isFalse);
    final held = _bottoms(tester);
    await tester.pump(const Duration(milliseconds: 500));
    expect(tester.binding.hasScheduledFrame, isFalse);
    expect(_bottoms(tester), equals(held));

    enabled.value = true;
    await tester.pump();
    expect(AmbientClock.instance.isRunning, isTrue);
    await tester.pump(const Duration(milliseconds: 200));
    expect(_bottoms(tester), isNot(equals(held)));
  });

  testWidgets('AmbientLoop phase, reverse and stop', (tester) async {
    final loop = AmbientLoop(const Duration(milliseconds: 660));
    final back = AmbientLoop(const Duration(milliseconds: 660), reverse: true);
    var ticks = 0;
    loop.addListener(() => ticks++);
    loop.start();
    back.start();
    final t0 = loop.value;
    await tester.pump(const Duration(milliseconds: 330));
    expect(ticks, 6);
    expect((loop.value - t0) % 1.0, closeTo(0.5, 0.01));
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 66));
      expect(loop.value, inInclusiveRange(0, 1));
      expect(back.value, inInclusiveRange(0, 1));
    }

    loop.stop(at: 0.25);
    expect(loop.value, 0.25);
    final seen = ticks;
    await tester.pump(const Duration(milliseconds: 330));
    expect(ticks, seen);
    expect(loop.value, 0.25);

    loop.dispose();
    back.dispose();
    expect(AmbientClock.instance.isRunning, isFalse);
  });
}
