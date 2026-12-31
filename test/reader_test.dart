import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/desk/reader/reader_header.dart';
import 'package:snippet/desk/reader/reader_search.dart';

void main() {
  test('search needs every word, in any order and case', () {
    const rows = [
      ('1', 'The Graphite header'),
      ('2', 'header only'),
      ('3', 'A header, in graphite'),
    ];
    expect(searchHits(rows, 'graphite HEADER'), ['1', '3']);
    expect(searchHits(rows, '  '), isEmpty);
  });

  test('previous match goes back in time and wraps', () {
    final shown = <String>[];
    final search = ReaderSearch(
        rows: () => const [('1', 'fix a'), ('2', 'no'), ('3', 'fix b')],
        onShow: shown.add);
    search.field.text = 'fix';
    search.changed();
    search.step(-1);
    search.step(-1);
    expect(shown, ['3', '1', '3']);
    search.dispose();
  });

  test('the needs-you timer keeps to one unit', () {
    expect(waitLabel(const Duration(seconds: 40)), '');
    expect(waitLabel(const Duration(minutes: 52)), '52m');
    expect(waitLabel(const Duration(hours: 5, minutes: 9)), '5h');
    expect(waitLabel(const Duration(days: 2, hours: 3)), '2d');
  });
}
