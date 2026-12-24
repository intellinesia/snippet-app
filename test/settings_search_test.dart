import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/desk/settings/settings_search.dart';

void main() {
  List<String> labels(String q) =>
      [for (final f in findSettings(q)) f.label];

  test('names come before words about them', () {
    expect(labels('voice').first, 'Voice');
    expect(labels('font').take(3),
        ['Theme and fonts', 'Interface font', 'Code font']);
    expect(labels('exa key').first, 'Exa search');
  });

  test('one wrong letter still finds it, from four letters', () {
    expect(labels('fomt').take(2), ['Interface font', 'Code font']);
    expect(labels('snoze'), ['Snooze']);
    expect(labels('voutl'), isEmpty);
    expect(labels('fnt'), isEmpty);
  });
}
