import AVFoundation
import AVKit
import Flutter
import MediaPlayer
import UIKit

// MARK: - Native HD Photo Saver (UIImageWriteToSavedPhotosAlbum)

private final class PhotoSaveHandler: NSObject {
  private var completion: ((Bool, String?) -> Void)?

  func save(image: UIImage, completion: @escaping (Bool, String?) -> Void) {
    self.completion = completion
    UIImageWriteToSavedPhotosAlbum(
      image,
      self,
      #selector(image(_:didFinishSavingWithError:contextInfo:)),
      nil
    )
  }

  @objc private func image(
    _ image: UIImage,
    didFinishSavingWithError error: Error?,
    contextInfo: UnsafeRawPointer
  ) {
    if let err = error {
      completion?(false, err.localizedDescription)
    } else {
      completion?(true, nil)
    }
    completion = nil
  }
}

// MARK: - AppDelegate

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var activePhotoSaver: PhotoSaveHandler?
  private var bgTaskId: UIBackgroundTaskIdentifier = .invalid
  private var audioRouteChannel: FlutterMethodChannel?
  private var routeObserver: NSObjectProtocol?

  private func currentAudioRouteMap() -> [String: Any] {
    if let output = AVAudioSession.sharedInstance().currentRoute.outputs.first {
      let port = output.portType
      if port != .builtInSpeaker && port != .builtInReceiver {
        return [
          "isExternal": true,
          "name": output.portName,
          "portType": port.rawValue,
        ]
      }
    }
    return [
      "isExternal": false,
      "name": "iPhone",
      "portType": "builtInSpeaker",
    ]
  }

  private func startRouteChangeObserver() {
    if let obs = routeObserver {
      NotificationCenter.default.removeObserver(obs)
      routeObserver = nil
    }
    routeObserver = NotificationCenter.default.addObserver(
      forName: AVAudioSession.routeChangeNotification,
      object: nil,
      queue: .main
    ) { [weak self] _ in
      guard let self = self else { return }
      self.audioRouteChannel?.invokeMethod(
        "onRouteChanged",
        arguments: self.currentAudioRouteMap()
      )
    }
  }

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    do {
      let session = AVAudioSession.sharedInstance()
      try session.setCategory(.playback, mode: .default, options: [])
      try session.setActive(true)
    } catch {}
    application.beginReceivingRemoteControlEvents()
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  private func beginBgTransitionTask() {
    endBgTransitionTask()
    bgTaskId = UIApplication.shared.beginBackgroundTask(withName: "KhangMusicTrackTransition") { [weak self] in
      self?.endBgTransitionTask()
    }
  }

  private func endBgTransitionTask() {
    if bgTaskId != .invalid {
      UIApplication.shared.endBackgroundTask(bgTaskId)
      bgTaskId = .invalid
    }
  }

  private func topMostViewController() -> UIViewController? {
    let scenes = UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
    let keyWindow = scenes
      .flatMap { $0.windows }
      .first { $0.isKeyWindow }
      ?? scenes.flatMap { $0.windows }.first
    var topVC = keyWindow?.rootViewController
    while let presented = topVC?.presentedViewController {
      topVC = presented
    }
    return topVC
  }

  private func findButton(in view: UIView) -> UIButton? {
    for sub in view.subviews {
      if let btn = sub as? UIButton {
        return btn
      }
      if let nested = findButton(in: sub) {
        return nested
      }
    }
    return nil
  }

  private func presentNativeRoutePicker(result: @escaping FlutterResult) {
    DispatchQueue.main.async { [weak self] in
      guard let self = self, let topVC = self.topMostViewController() else {
        result(false)
        return
      }
      let picker = AVRoutePickerView(frame: CGRect(x: -100, y: -100, width: 44, height: 44))
      if #available(iOS 13.0, *) {
        picker.prioritizesVideoDevices = false
      }
      topVC.view.addSubview(picker)
      if let button = self.findButton(in: picker) {
        button.sendActions(for: .touchUpInside)
      }
      DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
        picker.removeFromSuperview()
      }
      result(true)
    }
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)

    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "KhangNativePlugins") {
      let routeChannel = FlutterMethodChannel(
        name: "khang_music/audio_route",
        binaryMessenger: registrar.messenger()
      )
      self.audioRouteChannel = routeChannel
      routeChannel.setMethodCallHandler { [weak self] call, result in
        switch call.method {
        case "showRoutePicker":
          self?.presentNativeRoutePicker(result: result)
        case "getCurrentRoute":
          result(self?.currentAudioRouteMap())
        default:
          result(FlutterMethodNotImplemented)
        }
      }
      self.startRouteChangeObserver()

      let bgChannel = FlutterMethodChannel(
        name: "khang_music/bg_task",
        binaryMessenger: registrar.messenger()
      )
      bgChannel.setMethodCallHandler { [weak self] call, result in
        switch call.method {
        case "begin":
          self?.beginBgTransitionTask()
          result(nil)
        case "end":
          self?.endBgTransitionTask()
          result(nil)
        default:
          result(FlutterMethodNotImplemented)
        }
      }

      let photoChannel = FlutterMethodChannel(
        name: "khang_music/photo_saver",
        binaryMessenger: registrar.messenger()
      )
      photoChannel.setMethodCallHandler { [weak self] call, result in
        guard call.method == "saveImageBytes" else {
          result(FlutterMethodNotImplemented)
          return
        }
        guard let typedData = call.arguments as? FlutterStandardTypedData,
              let image = UIImage(data: typedData.data) else {
          result(FlutterError(code: "INVALID_IMAGE", message: "Invalid image data", details: nil))
          return
        }
        let saver = PhotoSaveHandler()
        self?.activePhotoSaver = saver
        saver.save(image: image) { success, errMsg in
          self?.activePhotoSaver = nil
          if success {
            result(true)
          } else {
            result(FlutterError(code: "SAVE_FAILED", message: errMsg ?? "Failed to save image", details: nil))
          }
        }
      }
    }
  }
}
