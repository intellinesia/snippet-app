import 'glass_setting_stub.dart'
    if (dart.library.io) 'glass_setting_io.dart' as impl;

/// SNIPPET_GLASS from the environment the app was started in, or empty.
String get glassSetting => impl.glassSetting;
