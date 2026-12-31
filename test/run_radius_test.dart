import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/chat/chat_style.dart' show runRadius;

void main() {
  test('a lone bubble is round all round', () {
    expect(runRadius(mine: false, first: true, last: true, round: 16),
        BorderRadius.circular(16));
  });

  test('a run joins on the sender side only', () {
    final mid = runRadius(mine: false, first: false, last: false, round: 16);
    expect(mid.topLeft, const Radius.circular(4));
    expect(mid.bottomLeft, const Radius.circular(4));
    expect(mid.topRight, const Radius.circular(16));
    expect(mid.bottomRight, const Radius.circular(16));

    final top = runRadius(mine: true, first: true, last: false, round: 18);
    expect(top.topRight, const Radius.circular(18));
    expect(top.bottomRight, const Radius.circular(4));
    expect(top.topLeft, const Radius.circular(18));
    expect(top.bottomLeft, const Radius.circular(18));
  });
}
