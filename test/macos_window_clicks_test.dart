import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// The Mac window must take clicks. A see-through window with a blur view
// added into the window's own frame view (beside the Flutter view, not under
// it inside the content view) left hover and keys working but sent no click
// to the app. The blur now is the content view's root and never answers a
// hit itself.

void main() {
  final src = File('macos/Runner/MainFlutterWindow.swift').readAsStringSync();

  test('no view is added beside the Flutter view in the window frame', () {
    expect(src, isNot(contains('positioned: .below')));
    expect(src, isNot(contains('installGlass(')));
  });

  test('the blur holds the Flutter view and skips itself in hit tests', () {
    expect(src, contains('host.view.addSubview(flutterViewController.view)'));
    expect(src, contains('final class GlassView: NSVisualEffectView'));
    expect(src, contains('return hit === self ? nil : hit'));
  });
}
