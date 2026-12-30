import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/screens/session.dart' show questionTakesComposer;

// One question with answers to tap keeps the message box on the desktop, and
// what's typed there is your own answer. Several questions, a multiple
// choice or an open question keep their own card.

Map<String, dynamic> ask(List<String> kinds) => {
      'questions': [
        for (final (i, k) in kinds.indexed)
          {
            'id': 'q$i',
            'text': 'Which width?',
            'answer_kind': {'kind': k, 'choices': const []},
          }
      ]
    };

void main() {
  test('only one question with answers to tap takes the message box', () {
    expect(questionTakesComposer(ask(['single_choice'])), isTrue);
    expect(questionTakesComposer(ask(['multi_choice'])), isFalse);
    expect(questionTakesComposer(ask(['free_text'])), isFalse);
    expect(questionTakesComposer(ask(['single_choice', 'single_choice'])),
        isFalse);
    expect(questionTakesComposer(const {}), isFalse);
  });
}
