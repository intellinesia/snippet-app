import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';

import 'ambient/controller.dart' show AmbientServiceModule;
import 'plain_error.dart';

/// What can keep Snippet running in the background. Each kind names the
/// Android foreground-service type it needs; add a kind here (and its type in
/// AndroidManifest.xml) to extend the service.
/// [inService] marks kinds whose work runs inside the service and so can
/// outlive the app; those are held under their own name.
enum BackgroundKind {
  ambient(ForegroundServiceTypes.microphone, inService: true),
  transfer(ForegroundServiceTypes.dataSync);

  const BackgroundKind(this.type, {this.inService = false});
  final ForegroundServiceTypes type;
  final bool inService;

  static BackgroundKind? byName(String name) {
    for (final k in values) {
      if (k.name == name) return k;
    }
    return null;
  }
}

/// Work that runs inside the service isolate for one [BackgroundKind], so it
/// keeps going even when the app's own isolate is gone. Kinds whose work runs
/// in the app isolate (downloads) need none: holding the service is enough
/// to stop Android freezing the process.
abstract class ServiceModule {
  Future<void> start();
  Future<void> stop();

  /// Data the app sent to the service; return true when it was for this module.
  bool receive(Object data) => false;
}

/// The module for [kind], if it does work inside the service. [stopSelf]
/// ends that kind (and the service, when nothing else holds it).
ServiceModule? _moduleFor(BackgroundKind kind, VoidCallback stopSelf) =>
    switch (kind) {
      BackgroundKind.ambient => AmbientServiceModule(stopSelf),
      BackgroundKind.transfer => null,
    };

const _kindsKey = 'bg_kinds';
const _typesKey = 'bg_types';
const _serviceId = 4711;

Set<BackgroundKind> _decode(Object? raw) => raw is String
    ? {
        for (final n in raw.split(','))
          if (BackgroundKind.byName(n) case final k?) k
      }
    : {};

String _encode(Iterable<BackgroundKind> kinds) =>
    kinds.map((k) => k.name).join(',');

@pragma('vm:entry-point')
void backgroundServiceEntry() {
  FlutterForegroundTask.setTaskHandler(_ServiceRouter());
}

/// Runs in the service isolate: starts and stops each kind's module as the
/// app's holds change.
class _ServiceRouter extends TaskHandler {
  final _modules = <BackgroundKind, ServiceModule?>{};

  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {
    await _sync(
        _decode(await FlutterForegroundTask.getData<String>(key: _kindsKey)));
  }

  Future<void> _sync(Set<BackgroundKind> kinds) async {
    for (final k in _modules.keys.toList()) {
      if (!kinds.contains(k)) await _modules.remove(k)?.stop();
    }
    for (final k in kinds) {
      if (_modules.containsKey(k)) continue;
      final m = _moduleFor(k, () => unawaited(_drop(k)));
      _modules[k] = m;
      await m?.start();
    }
  }

  Future<void> _drop(BackgroundKind kind) async {
    await _modules.remove(kind)?.stop();
    final left =
        _decode(await FlutterForegroundTask.getData<String>(key: _kindsKey))
          ..remove(kind);
    await FlutterForegroundTask.saveData(key: _kindsKey, value: _encode(left));
    FlutterForegroundTask.sendDataToMain({_kindsKey: _encode(left)});
    if (left.isEmpty) await FlutterForegroundTask.stopService();
  }

  @override
  void onReceiveData(Object data) {
    if (data is Map && data[_kindsKey] is String) {
      unawaited(_sync(_decode(data[_kindsKey])));
      return;
    }
    for (final m in _modules.values) {
      if (m?.receive(data) ?? false) return;
    }
  }

  @override
  void onRepeatEvent(DateTime timestamp) {}

  @override
  Future<void> onDestroy(DateTime timestamp, bool isTimeout) async {
    for (final m in _modules.values) {
      await m?.stop();
    }
    _modules.clear();
  }
}

/// The app side of Snippet's one Android foreground service. Anything that
/// must survive the app leaving the screen calls [hold] with its own id and
/// [release] when done; the service runs while any hold remains. Elsewhere
/// than Android every call is a no-op.
class BackgroundWork {
  BackgroundWork._();

  static bool get supported => !kIsWeb && Platform.isAndroid;

  static final _holds = <String, BackgroundKind>{};
  static Set<ForegroundServiceTypes> _types = {};
  static Future<void> _queue = Future.value();
  static bool _ready = false;

  /// Opens the channel for data from the service; safe to call repeatedly.
  static void prepare() => _init();

  static void _init() {
    if (_ready || !supported) return;
    _ready = true;
    FlutterForegroundTask.initCommunicationPort();
    FlutterForegroundTask.addTaskDataCallback((data) {
      if (data is Map && data[_kindsKey] is String) {
        final left = _decode(data[_kindsKey]);
        _holds.removeWhere((_, k) => !left.contains(k));
      }
    });
  }

  /// Whether [kind] is held, including by a service that outlived the app.
  static Future<bool> isHeld(BackgroundKind kind) async {
    if (!supported) return false;
    await _serial(() async => null);
    return _holds.containsValue(kind);
  }

  /// Keep the service running for [kind] under [id]. Returns an error
  /// message when Android refused to start it.
  static Future<String?> hold(String id, BackgroundKind kind) {
    if (!supported) return Future.value();
    return _serial(() async {
      final next = {..._holds, id: kind};
      final error = await _apply(next);
      if (error == null) {
        _holds
          ..clear()
          ..addAll(next);
      }
      return error;
    });
  }

  static Future<void> release(String id) {
    if (!supported) return Future.value();
    return _serial(() async {
      if (!_holds.containsKey(id)) return null;
      final next = {..._holds}..remove(id);
      await _apply(next);
      _holds
        ..clear()
        ..addAll(next);
      return null;
    });
  }

  static bool _restored = false;

  /// A relaunched app holds nothing, but the service may still be running
  /// in-service kinds it started before; adopt those so they can be released.
  static Future<void> _restore() async {
    if (_restored) return;
    _restored = true;
    if (!await FlutterForegroundTask.isRunningService) return;
    final saved =
        _decode(await FlutterForegroundTask.getData<String>(key: _kindsKey));
    for (final k in saved) {
      if (k.inService) _holds.putIfAbsent(k.name, () => k);
    }
  }

  static Future<String?> _serial(Future<String?> Function() job) {
    _init();
    final done = Completer<String?>();
    _queue = _queue.then((_) async {
      try {
        await _restore();
        done.complete(await job());
      } catch (e) {
        done.complete(shownError(thrownText(e)));
      }
    });
    return done.future;
  }

  static Future<String?> _apply(Map<String, BackgroundKind> holds) async {
    final kinds = holds.values.toSet();
    final running = await FlutterForegroundTask.isRunningService;
    await FlutterForegroundTask.saveData(key: _kindsKey, value: _encode(kinds));
    if (kinds.isEmpty) {
      if (running) await FlutterForegroundTask.stopService();
      _types = {};
      return null;
    }
    final notice = _notice(holds);
    if (running) {
      if (_types.isEmpty) {
        _types =
            _decode(await FlutterForegroundTask.getData<String>(key: _typesKey))
                .map((k) => k.type)
                .toSet();
      }
      final need = kinds.map((k) => k.type).toSet();
      if (_types.containsAll(need)) {
        FlutterForegroundTask.sendDataToTask({_kindsKey: _encode(kinds)});
        await FlutterForegroundTask.updateService(
            notificationTitle: notice.$1, notificationText: notice.$2);
        return null;
      }
      // Android fixes a service's types when it starts, so a kind needing a
      // new type restarts it.
      await FlutterForegroundTask.stopService();
    }
    final ambient = kinds.contains(BackgroundKind.ambient);
    FlutterForegroundTask.init(
      androidNotificationOptions: ambient
          ? AndroidNotificationOptions(
              channelId: 'ambient_listening',
              channelName: 'Ambient listening',
              channelDescription:
                  'Shown while Snippet listens in the background.',
              onlyAlertOnce: true,
            )
          : AndroidNotificationOptions(
              channelId: 'background_work',
              channelName: 'Background work',
              channelDescription:
                  'Shown while Snippet finishes work, such as a download, '
                  'after you leave the app.',
              channelImportance: NotificationChannelImportance.MIN,
              priority: NotificationPriority.MIN,
              onlyAlertOnce: true,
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
      serviceTypes: [for (final k in kinds) k.type],
      notificationTitle: notice.$1,
      notificationText: notice.$2,
      callback: backgroundServiceEntry,
    );
    if (result is ServiceRequestFailure &&
        !await FlutterForegroundTask.isRunningService) {
      await FlutterForegroundTask.saveData(
          key: _kindsKey, value: _encode(_holds.values.toSet()));
      return shownError(thrownText(result.error));
    }
    _types = {for (final k in kinds) k.type};
    await FlutterForegroundTask.saveData(key: _typesKey, value: _encode(kinds));
    return null;
  }

  static (String, String) _notice(Map<String, BackgroundKind> holds) {
    final transfers =
        holds.values.where((k) => k == BackgroundKind.transfer).length;
    final files = transfers == 1 ? '1 download' : '$transfers downloads';
    if (holds.containsValue(BackgroundKind.ambient)) {
      return (
        'Snippet is listening',
        transfers == 0
            ? 'Ambient listening is on'
            : 'Ambient listening is on, $files in progress'
      );
    }
    return ('Finishing in the background', '$files in progress');
  }
}
