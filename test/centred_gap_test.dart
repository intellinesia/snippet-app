import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/desk/reader/density.dart';

class _Piece extends StatelessWidget implements CentredPiece {
  const _Piece();
  @override
  Widget build(BuildContext context) => const SizedBox();
}

// A picture or preview in the middle of a chat keeps clear room above and
// below, never less than the gap between messages and never doubled.
void main() {
  test('a centred piece widens a small gap to the one between messages', () {
    expect(kCentredGap, kGapMedium);
    expect(gapAroundCentred(kGapSmall, row: const _Piece()), kCentredGap);
    expect(gapAroundCentred(kGapSmall, row: const SizedBox(), above: const _Piece()),
        kCentredGap);
  });

  test('a wider gap stays as it is, so the room is not doubled', () {
    expect(gapAroundCentred(kGapLarge, row: const _Piece()), kGapLarge);
    expect(gapAroundCentred(kGapLarge, row: null, above: const _Piece()),
        kGapLarge);
  });

  test('rows with no centred piece keep their gap', () {
    expect(gapAroundCentred(kGapSmall, row: const SizedBox()), kGapSmall);
  });
}
