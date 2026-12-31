import AVFoundation
import Flutter
import UIKit
import UserNotifications
// For FlutterLocalNotificationsPlugin.setPluginRegistrantCallback.
import flutter_local_notifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // Taps, Approve/Deny/Reply actions and foreground banners reach Flutter
    // only when the app is the notification center's delegate.
    UNUserNotificationCenter.current().delegate = self as? UNUserNotificationCenterDelegate
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    // Approve, Deny and Reply run in a background isolate when the app is not
    // open; that isolate needs the plugins registered too.
    FlutterLocalNotificationsPlugin.setPluginRegistrantCallback { registry in
      GeneratedPluginRegistrant.register(with: registry)
    }
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "VideoStill") {
      VideoStill.register(with: registrar.messenger())
    }
  }
}

/// A video's first frame and its length, read by the system's own media
/// reader straight from its address. The reader asks for byte ranges, so it
/// fetches the file's index and the first picture, not the whole video.
enum VideoStill {
  static func register(with messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "snippet/video_still", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      guard call.method == "still",
        let args = call.arguments as? [String: Any],
        let text = args["url"] as? String,
        let url = URL(string: text)
      else {
        result(call.method == "still" ? nil : FlutterMethodNotImplemented)
        return
      }
      let width = (args["width"] as? Int) ?? 640
      DispatchQueue.global(qos: .utility).async {
        let asset = AVURLAsset(url: url)
        let make = AVAssetImageGenerator(asset: asset)
        make.appliesPreferredTrackTransform = true
        make.maximumSize = CGSize(width: width, height: width)
        make.requestedTimeToleranceBefore = .zero
        make.requestedTimeToleranceAfter = CMTime(seconds: 2, preferredTimescale: 600)
        var answer: [String: Any]? = nil
        if let frame = try? make.copyCGImage(at: .zero, actualTime: nil),
          let jpeg = UIImage(cgImage: frame).jpegData(compressionQuality: 0.82)
        {
          let seconds = CMTimeGetSeconds(asset.duration)
          answer = [
            "jpeg": FlutterStandardTypedData(bytes: jpeg),
            "ms": seconds.isFinite ? Int(seconds * 1000) : 0,
          ]
        }
        DispatchQueue.main.async { result(answer) }
      }
    }
  }
}
