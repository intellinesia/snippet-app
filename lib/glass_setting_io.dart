import 'dart:io' show Platform;

String get glassSetting => Platform.environment['SNIPPET_GLASS'] ?? '';
