import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:permission_handler/permission_handler.dart';

import '../api.dart';
import '../background_work.dart';
import '../models.dart';
import '../platform.dart';
import '../plain_error.dart';
import 'capture.dart';
import 'voice.dart';
import 'hold.dart';
import 'uploader.dart';

/// Ambient listening inside the shared background service, so capture keeps
/// running while the app is closed.
class AmbientServiceModule extends ServiceModule {
  AmbientServiceModule(this._stopSelf);
  final VoidCallback _stopSelf;
  AmbientCapture? _capture;
  StreamSubscription<AmbientStatus>? _sub;

  @override
  Future<void> start() async {
    try {
      final url = await FlutterForegroundTask.getData<String>(key: 'ambient_url');
      final token = await FlutterForegroundTask.getData<String>(key: 'ambient_token');
      final device = await FlutterForegroundTask.getData<String>(key: 'ambient_device');
      final label = await FlutterForegroundTask.getData<String>(key: 'ambient_label');
      if (url == null || token == null) {
        _stopSelf();
        return;
      }
      final capture = AmbientCapture(
          AmbientUploader(
              baseUrl: url, token: token, device: device ?? 'android', label: label ?? ''));
      _capture = capture;
      _sub = capture.status.listen((status) {
        FlutterForegroundTask.sendDataToMain(status.toMap());
        if (status.displaced) {
          _stopSelf();
          return;
        }
        if (status.error != null) {
          FlutterForegroundTask.updateService(
            notificationTitle: 'Snippet is listening',
            notificationText: status.error!,
          );
        }
      });
      await capture.start();
    } catch (e) {
      FlutterForegroundTask.sendDataToMain(
          AmbientStatus(error: shownError('Could not start listening: ${thrownText(e)}')).toMap());
      _stopSelf();
    }
  }

  @override
  bool receive(Object data) => AmbientHold.receive(data);

  @override
  Future<void> stop() async {
    await _sub?.cancel();
    _sub = null;
    await _capture?.dispose();
    _capture = null;
  }
}

abstract class AmbientControl implements Listenable {
  AmbientStatus get status;
  bool get running;
  ValueListenable<AmbientVoice?> get voice;
  ValueListenable<AmbientStateEvent?>? get stateListenable => null;
  bool get supportsMute => false;
  bool get muted => false;
  Future<void> toggleMute() async {}
  Future<void> bind();
  Future<String> get deviceId;
  Future<String?> start(DaemonClient client);
  Future<void> stop();
  Future<bool> get ignoringBattery;
  Future<void> requestBatteryExemption();
  Future<(AmbientSettings?, String?)> setEnabled(DaemonClient client, bool on);
}

class AmbientController extends ChangeNotifier implements AmbientControl {
  AmbientController._();
  static final AmbientController instance = AmbientController._();

  static bool get supported => !kIsWeb;
  static bool get _android => !kIsWeb && Platform.isAndroid;

  @override
  AmbientStatus status = const AmbientStatus();
  AmbientCapture? _local;
  StreamSubscription<AmbientStatus>? _localSub;
  bool _bound = false;
  bool _initialised = false;
  static final ValueNotifier<AmbientVoice?> _emptyVoice = ValueNotifier(null);

  @override
  bool get running => status.running;

  @override
  ValueListenable<AmbientVoice?> get voice => _local?.voiceListenable ?? _emptyVoice;

  @override
  ValueListenable<AmbientStateEvent?>? get stateListenable => null;

  @override
  bool get supportsMute => false;

  @override
  bool get muted => false;

  @override
  Future<void> toggleMute() async {}

  @override
  Future<String> get deviceId async {
    try {
      return (await _identity).$1;
    } catch (_) {
      return '';
    }
  }

  Future<(String, String)> get _identity async =>
      kIsWeb ? ('web', 'Browser') : await ambientDeviceIdentity();

  void _init() {
    if (_initialised) return;
    _initialised = true;
    if (_android) BackgroundWork.prepare();
  }

  @override
  Future<void> bind() async {
    _init();
    if (_bound) return;
    _bound = true;
    if (_android) {
      FlutterForegroundTask.addTaskDataCallback(_onTaskData);
      if (await BackgroundWork.isHeld(BackgroundKind.ambient)) {
        status = AmbientStatus(
            running: true,
            segments: status.segments,
            pending: status.pending);
        notifyListeners();
      }
    }
  }

  void _onTaskData(Object data) {
    if (data is Map && !data.containsKey('bg_kinds')) {
      status = AmbientStatus.fromMap(data.cast<Object?, Object?>());
      notifyListeners();
    }
  }

  @override
  Future<String?> start(DaemonClient client) async {
    if (!supported) return 'Ambient listening is not available in the browser.';
    _init();
    final granted = kMobile
        ? (await Permission.microphone.request()).isGranted
        : true;
    if (!granted) return 'Microphone permission is required.';
    final (deviceId, deviceLabel) = await _identity;
    try {
      await client.claimAmbientLease(deviceId, deviceLabel);
    } catch (e) {
      return shownError('Could not claim listening: ${thrownText(e)}');
    }
    if (_android) {
      final notifications = await FlutterForegroundTask.checkNotificationPermission();
      if (notifications != NotificationPermission.granted) {
        await FlutterForegroundTask.requestNotificationPermission();
      }
      await FlutterForegroundTask.saveData(key: 'ambient_url', value: client.baseUrl);
      await FlutterForegroundTask.saveData(key: 'ambient_token', value: client.token);
      await FlutterForegroundTask.saveData(key: 'ambient_device', value: deviceId);
      await FlutterForegroundTask.saveData(key: 'ambient_label', value: deviceLabel);
      final error = await BackgroundWork.hold(
          BackgroundKind.ambient.name, BackgroundKind.ambient);
      if (error != null) return error;
      if (AmbientHold.local) AmbientHold.publishCurrent();
      status = const AmbientStatus(running: true);
      notifyListeners();
      return null;
    }
    await _localSub?.cancel();
    await _local?.dispose();
    _local = null;
    try {
      final capture = AmbientCapture(AmbientUploader(
          baseUrl: client.baseUrl,
          token: client.token,
          device: deviceId,
          label: deviceLabel));
      _local = capture;
      _localSub = capture.status.listen((s) {
        status = s;
        notifyListeners();
      });
      await capture.start();
      return null;
    } catch (e) {
      await _localSub?.cancel();
      await _local?.dispose();
      _local = null;
      return shownError('Could not start listening: ${thrownText(e)}');
    }
  }

  @override
  Future<void> stop() async {
    if (_android) {
      await BackgroundWork.release(BackgroundKind.ambient.name);
    } else {
      await _localSub?.cancel();
      await _local?.dispose();
      _local = null;
    }
    status = AmbientStatus(segments: status.segments, pending: status.pending);
    notifyListeners();
  }

  @override
  Future<bool> get ignoringBattery async =>
      !_android || await FlutterForegroundTask.isIgnoringBatteryOptimizations;

  @override
  Future<void> requestBatteryExemption() async {
    if (_android) await FlutterForegroundTask.requestIgnoreBatteryOptimization();
  }

  @override
  Future<(AmbientSettings?, String?)> setEnabled(DaemonClient client, bool on) async {
    try {
      if (on) {
        var saved = await client.setAmbientSettings(enabled: true);
        final error = await start(client);
        if (error != null) {
          saved = await client.setAmbientSettings(enabled: false);
          return (saved, error);
        }
        return (saved, null);
      }
      await stop();
      return (await client.setAmbientSettings(enabled: false), null);
    } catch (e) {
      return (null, shownError(thrownText(e)));
    }
  }
}
