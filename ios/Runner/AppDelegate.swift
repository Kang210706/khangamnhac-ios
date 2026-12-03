import AVFoundation
import AVKit
import Flutter
import UIKit

// MARK: - Native AirPlay / Bluetooth Route Picker Platform View

final class AirPlayPickerViewFactory: NSObject, FlutterPlatformViewFactory {
  func create(
    withFrame frame: CGRect,
    viewIdentifier viewId: Int64,
    arguments args: Any?
  ) -> FlutterPlatformView {
    return AirPlayPickerPlatformView(frame: frame)
  }
}

final class AirPlayPickerPlatformView: NSObject, FlutterPlatformView {
  private let routePicker: AVRoutePickerView

  init(frame: CGRect) {
    let picker = AVRoutePickerView(frame: frame)
    picker.tintColor = UIColor.white
    picker.activeTintColor = UIColor.systemBlue
    picker.backgroundColor = .clear
    if #available(iOS 13.0, *) {
      picker.prioritizesVideoDevices = false
    }
    self.routePicker = picker
    super.init()
  }

  func view() -> UIView {
    return routePicker
  }
}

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

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)

    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "KhangNativePlugins") {
      registrar.register(
        AirPlayPickerViewFactory(),
        withId: "khang_music/airplay_picker"
      )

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
