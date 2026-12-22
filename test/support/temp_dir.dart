import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// A folder removed after the test. Windows refuses while the fake clock holds
/// a file read open, so a failed clean-up is left to the system.
Directory testTempDir(String prefix) {
  final dir = Directory.systemTemp.createTempSync(prefix);
  addTearDown(() {
    try {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    } on FileSystemException {
      if (!Platform.isWindows) rethrow;
    }
  });
  return dir;
}
