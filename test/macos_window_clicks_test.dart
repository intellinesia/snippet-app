import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// The Mac window must take clicks. A see-through window with a blur view
// added into the window's own frame view (beside the Flutter view, not inside
// it) left hover and keys working but sent no click to the app.

void main() {
  // Windows checks the file out with CRLF line ends.
  final src = File('macos/Runner/MainFlutterWindow.swift')
      .readAsStringSync()
      .replaceAll('\r\n', '\n');
  final start = src.indexOf('override func awakeFromNib()');
  final end = start < 0 ? -1 : src.indexOf('\n  }\n', start);
  final body = start < 0 || end < 0 ? src : src.substring(start, end);

  test('the main window stays opaque', () {
    expect(start, isNonNegative);
    expect(body, isNot(contains('self.isOpaque = false')));
    expect(body, isNot(contains('self.backgroundColor = .clear')));
  });

  test('no view is added beside the Flutter view in the window frame', () {
    expect(src, isNot(contains('frame.addSubview(view, positioned: .below')));
    expect(body, isNot(contains('installGlass(')));
  });
}
