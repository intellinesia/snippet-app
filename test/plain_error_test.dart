import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/plain_error.dart';

void main() {
  test('an error says what failed and what to do', () {
    for (final (raw, plain) in [
      (
        'Failed to list tasks (HTTP 500): {"trace":1}',
        "Couldn't load tasks. Try again."
      ),
      (
        'Failed to rename (HTTP 409): that name is taken',
        "Couldn't rename. That name is taken."
      ),
      ('Failed to rename (HTTP 404): {}', "Couldn't rename. Try again."),
      (
        'ClientException with SocketException: refused, uri=http://h/x?token=abc',
        "Couldn't reach this machine. Check the connection and try again."
      ),
      (
        'Could not save pin: TimeoutException after 0:00:20',
        "Couldn't save pin. Check the connection and try again."
      ),
      ('Exception: model not found', 'Model not found.'),
      ('Changed since you looked.', 'Changed since you looked.'),
    ]) {
      expect(plainErrorText(raw), plain);
    }
  });

  test('copied details never carry the token', () {
    expect(redactToken('uri=http://h/x?token=abc&a=1'),
        'uri=http://h/x?token=…&a=1');
  });
}
