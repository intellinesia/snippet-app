import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/macos_system.dart';

// Asking the window whether it is in full screen never throws, even where
// no native side answers, and the window's own word moves the value.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('full screen: no answer is no error; the window says when it changes',
      () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final shown = MacOSSystem.fullScreen;
    await Future<void>.delayed(Duration.zero);
    expect(shown.value, isFalse);
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
            MacOSSystem.channel.name,
            MacOSSystem.channel.codec.encodeMethodCall(
                const MethodCall('fullScreen', {'on': true})),
            (_) {});
    expect(shown.value, isTrue);
  });
}
