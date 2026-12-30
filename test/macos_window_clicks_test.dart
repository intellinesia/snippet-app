import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// The Mac window must take clicks. A see-through window with a blur view
// added into the window's own frame view (beside the Flutter view, not inside
// it) left hover and keys working but sent no click to the app.

void main() {
  final src = File('macos/Runner/MainFlutterWindow.swift').readAsStringSync();
  final start = src.indexOf('override func awakeFromNib()');
  final body = src.substring(start, src.indexOf('\n  }\n', start));

  test('the main window stays opaque', () {
    expect(body, isNot(contains('self.isOpaque = false')));
    expect(body, isNot(contains('self.backgroundColor = .clear')));
  });

  test('no view is added beside the Flutter view in the window frame', () {
    expect(src, isNot(contains('frame.addSubview(view, positioned: .below')));
    expect(body, isNot(contains('installGlass(')));
  });
}
