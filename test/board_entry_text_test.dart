import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/models.dart';

BoardEntry _e(String summary) =>
    BoardEntry.fromJson({'summary': summary, 'kind': 'dispatched'});

void main() {
  test('task log rows drop the task id and the repeated title', () {
    expect(
        boardEntryText(
            _e('55525366-26ee-4bb6-bbad-f043b681e46c — offered to you: '
                'Audit grouped wakes list'),
            taskTitle: 'Audit grouped wakes list'),
        'Offered to you');
    expect(
        boardEntryText(
            _e('55525366-26ee-4bb6-bbad-f043b681e46c - done: Wakes list '
                'sorted by next run')),
        'Done: Wakes list sorted by next run');
  });

  test('ids inside the text go too', () {
    expect(
        boardEntryText(_e(
            'handed to 1f894b89-0000-4bb6-bbad-f043b681e46c for review')),
        isNot(contains('1f894b89')));
    expect(boardEntryText(_e('Noted the plan')), 'Noted the plan');
  });
}
