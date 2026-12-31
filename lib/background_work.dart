import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';

import 'plain_error.dart';

/// Android foreground work that holds the process alive while files transfer.
enum BackgroundKind { transfer }

const _kindsKey = 'bg_kinds';
const _typesKey = 'bg_types';
const _serviceId = 4711;
const _legacyCredentials = [
  'ambient_url',
  'ambient_token',
  'ambient_device',
  'ambient_label',
];

@pragma('vm:entry-point')
void backgroundServiceEntry() {
  FlutterForegroundTask.setTaskHandler(_TransferTask());
}

class _TransferTask extends TaskHandler {
  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {}

  @override
  void onRepeatEvent(DateTime timestamp) {}

  @override
  Future<void> onDestroy(DateTime timestamp, bool isTimeout) async {}
}

class BackgroundWork {
  BackgroundWork._();

  static bool get supported => !kIsWeb && Platform.isAndroid;

  static final _holds = <String>{};
  static Future<void> _queue = Future.value();
  static bool _migrated = false;

  /// Retire any persisted microphone service and credentials from old builds.
  /// Do not restart it or transfer these credentials to the Duplex experiment.
  static Future<void> retireLegacyAmbient() async {
    if (!supported) return;
    await _serial(() async => null);
  }

  static Future<void> _migrate() async {
    if (_migrated) return;
    FlutterForegroundTask.initCommunicationPort();
    final kinds = await FlutterForegroundTask.getData<String>(key: _kindsKey);
    final types = await FlutterForegroundTask.getData<String>(key: _typesKey);
    final hadLegacyMic =
        kinds?.split(',').contains('ambient') == true ||
        types?.split(',').contains('ambient') == true;
    if (hadLegacyMic) {
      await FlutterForegroundTask.removeData(key: _kindsKey);
      await FlutterForegroundTask.removeData(key: _typesKey);
      if (await FlutterForegroundTask.isRunningService) {
        await FlutterForegroundTask.stopService();
      }
    }
    for (final key in _legacyCredentials) {
      await FlutterForegroundTask.removeData(key: key);
    }
    _migrated = true;
  }

  static Future<String?> hold(String id, BackgroundKind kind) {
    if (!supported) return Future.value();
    return _serial(() async {
      final next = {..._holds, id};
      final error = await _apply(next);
      if (error == null) {
        _holds
          ..clear()
          ..addAll(next);
      }
      return error;
    });
  }

  static Future<void> release(String id) async {
    if (!supported) return;
    await _serial(() async {
      if (!_holds.contains(id)) return null;
      final next = {..._holds}..remove(id);
      await _apply(next);
      _holds
        ..clear()
        ..addAll(next);
      return null;
    });
  }

  static Future<String?> _serial(Future<String?> Function() job) {
    final done = Completer<String?>();
    _queue = _queue.then((_) async {
      try {
        await _migrate();
        done.complete(await job());
      } catch (e) {
        done.complete(shownError(thrownText(e)));
      }
    });
    return done.future;
  }

  static Future<String?> _apply(Set<String> holds) async {
    final running = await FlutterForegroundTask.isRunningService;
    if (holds.isEmpty) {
      if (running) await FlutterForegroundTask.stopService();
      await FlutterForegroundTask.removeData(key: _kindsKey);
      await FlutterForegroundTask.removeData(key: _typesKey);
      return null;
    }
    const title = 'Finishing in the background';
    final files = holds.length == 1
        ? '1 download'
        : '${holds.length} downloads';
    final text = '$files in progress';
    if (running) {
      await FlutterForegroundTask.updateService(
        notificationTitle: title,
        notificationText: text,
      );
      return null;
    }
    FlutterForegroundTask.init(
      androidNotificationOptions: AndroidNotificationOptions(
        channelId: 'background_work',
        channelName: 'Background work',
        channelDescription: 'Shown while Snippet finishes a download.',
        channelImportance: NotificationChannelImportance.MIN,
        priority: NotificationPriority.MIN,
      ),
      iosNotificationOptions: const IOSNotificationOptions(),
      foregroundTaskOptions: ForegroundTaskOptions(
        eventAction: ForegroundTaskEventAction.nothing(),
        autoRunOnBoot: false,
        allowWakeLock: true,
        allowWifiLock: true,
        allowAutoRestart: false,
      ),
    );
    final result = await FlutterForegroundTask.startService(
      serviceId: _serviceId,
      serviceTypes: [ForegroundServiceTypes.dataSync],
      notificationTitle: title,
      notificationText: text,
      callback: backgroundServiceEntry,
    );
    if (result is ServiceRequestFailure &&
        !await FlutterForegroundTask.isRunningService) {
      return shownError(thrownText(result.error));
    }
    return null;
  }
}
