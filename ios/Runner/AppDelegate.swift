import AVFoundation
import AVKit
import Flutter
import MediaToolbox
import UIKit

// MARK: - Lock-free 5-Band Parametric Biquad EQ (60Hz, 230Hz, 910Hz, 3.6kHz, 14kHz)

private struct BiquadCoeffs {
  var b0: Float = 1.0
  var b1: Float = 0.0
  var b2: Float = 0.0
  var a1: Float = 0.0
  var a2: Float = 0.0
}

private struct BiquadState {
  var z1: Float = 0.0
  var z2: Float = 0.0
}

private final class NativeEqTapContext {
  var sampleRate: Double = 44100.0
  var channels: Int = 2
  var states: [[BiquadState]] = []
  var lastVersion: Int64 = -1
  var localCoeffs: [BiquadCoeffs] = Array(repeating: BiquadCoeffs(), count: 5)
  var localEnabled: Bool = false
  var localGlobalGainLinear: Float = 1.0
}

final class NativeAudioEqualizer {
  static let shared = NativeAudioEqualizer()

  static let bandFrequencies: [Double] = [60.0, 230.0, 910.0, 3600.0, 14000.0]

  private let lock = NSLock()
  private var enabled: Bool = false
  private var gainsDb: [Double] = [0.0, 0.0, 0.0, 0.0, 0.0]
  private var version: Int64 = 0
  private var swizzled: Bool = false

  private let audioUnitEQ = AVAudioUnitEQ(numberOfBands: 5)

  private init() {
    for i in 0..<5 {
      let band = audioUnitEQ.bands[i]
      band.filterType = .parametric
      band.frequency = Float(Self.bandFrequencies[i])
      band.bandwidth = 1.0
      band.gain = 0.0
      band.bypass = false
    }
    audioUnitEQ.bypass = true
  }

  func installPlayerHook() {
    guard !swizzled else { return }
    swizzled = true
    let cls: AnyClass = AVPlayer.self
    let origSel = #selector(AVPlayer.replaceCurrentItem(with:))
    let swizSel = #selector(AVPlayer.khang_replaceCurrentItem(with:))
    if let m1 = class_getInstanceMethod(cls, origSel),
       let m2 = class_getInstanceMethod(cls, swizSel) {
      method_exchangeImplementations(m1, m2)
    }
  }

  func setEnabled(_ value: Bool) {
    lock.lock()
    enabled = value
    audioUnitEQ.bypass = !value
    version &+= 1
    lock.unlock()
  }

  func setBandGains(_ gains: [Double]) {
    guard gains.count == 5 else { return }
    lock.lock()
    gainsDb = gains.map { max(-12.0, min(12.0, $0)) }
    for i in 0..<5 {
      audioUnitEQ.bands[i].gain = Float(gainsDb[i])
    }
    let maxBoost = gainsDb.max() ?? 0.0
    audioUnitEQ.globalGain = maxBoost > 0.0 ? Float(-maxBoost * 0.45) : 0.0
    version &+= 1
    lock.unlock()
  }

  fileprivate func snapshot(sampleRate: Double) -> (
    version: Int64,
    enabled: Bool,
    coeffs: [BiquadCoeffs],
    globalGainLinear: Float
  ) {
    lock.lock()
    let v = version
    let en = enabled
    let gains = gainsDb
    lock.unlock()

    var coeffs = Array(repeating: BiquadCoeffs(), count: 5)
    let sr = max(8000.0, sampleRate)
    for i in 0..<5 {
      coeffs[i] = Self.makePeakingBiquad(
        frequency: Self.bandFrequencies[i],
        sampleRate: sr,
        q: 1.0,
        gainDb: gains[i]
      )
    }
    let maxBoost = gains.max() ?? 0.0
    let compDb = maxBoost > 0.0 ? (-maxBoost * 0.45) : 0.0
    let globalLinear = Float(pow(10.0, compDb / 20.0))
    return (v, en, coeffs, globalLinear)
  }

  private static func makePeakingBiquad(
    frequency: Double,
    sampleRate: Double,
    q: Double,
    gainDb: Double
  ) -> BiquadCoeffs {
    if abs(gainDb) < 0.05 {
      return BiquadCoeffs()
    }
    let a = pow(10.0, gainDb / 40.0)
    let w0 = 2.0 * Double.pi * min(frequency, sampleRate * 0.45) / sampleRate
    let cosW0 = cos(w0)
    let sinW0 = sin(w0)
    let alpha = sinW0 / (2.0 * q)

    let b0 = 1.0 + alpha * a
    let b1 = -2.0 * cosW0
    let b2 = 1.0 - alpha * a
    let a0 = 1.0 + alpha / a
    let a1 = -2.0 * cosW0
    let a2 = 1.0 - alpha / a

    return BiquadCoeffs(
      b0: Float(b0 / a0),
      b1: Float(b1 / a0),
      b2: Float(b2 / a0),
      a1: Float(a1 / a0),
      a2: Float(a2 / a0)
    )
  }

  func attachTap(to item: AVPlayerItem) {
    let asset = item.asset
    let attachForTrack: (AVAssetTrack) -> Void = { track in
      var callbacks = MTAudioProcessingTapCallbacks(
        version: kMTAudioProcessingTapCallbacksVersion_0,
        clientInfo: Unmanaged.passRetained(NativeEqTapContext()).toOpaque(),
        init: { _, clientInfo, tapStorageOut in
          tapStorageOut.pointee = clientInfo
        },
        finalize: { tap in
          let ptr = MTAudioProcessingTapGetStorage(tap)
          Unmanaged<NativeEqTapContext>.fromOpaque(ptr).release()
        },
        prepare: { tap, _, processingFormat in
          let ctx = Unmanaged<NativeEqTapContext>
            .fromOpaque(MTAudioProcessingTapGetStorage(tap))
            .takeUnretainedValue()
          let asbd = processingFormat.pointee
          ctx.sampleRate = asbd.mSampleRate > 0 ? asbd.mSampleRate : 44100.0
          ctx.channels = max(1, Int(asbd.mChannelsPerFrame))
          ctx.states = Array(
            repeating: Array(repeating: BiquadState(), count: 5),
            count: ctx.channels
          )
          ctx.lastVersion = -1
        },
        unprepare: { _ in },
        process: { tap, numberFrames, _, bufferListInOut, numberFramesOut, flagsOut in
          let status = MTAudioProcessingTapGetSourceAudio(
            tap,
            numberFrames,
            bufferListInOut,
            flagsOut,
            nil,
            numberFramesOut
          )
          guard status == noErr else { return }

          let ctx = Unmanaged<NativeEqTapContext>
            .fromOpaque(MTAudioProcessingTapGetStorage(tap))
            .takeUnretainedValue()

          let snap = NativeAudioEqualizer.shared.snapshot(sampleRate: ctx.sampleRate)
          if snap.version != ctx.lastVersion {
            ctx.lastVersion = snap.version
            ctx.localEnabled = snap.enabled
            ctx.localCoeffs = snap.coeffs
            ctx.localGlobalGainLinear = snap.globalGainLinear
          }
          guard ctx.localEnabled else { return }

          let frameCount = Int(numberFramesOut.pointee)
          guard frameCount > 0 else { return }

          let abl = UnsafeMutableAudioBufferListPointer(bufferListInOut)
          let gain = ctx.localGlobalGainLinear
          for ch in 0..<min(abl.count, ctx.states.count) {
            guard let mData = abl[ch].mData else { continue }
            let samples = mData.assumingMemoryBound(to: Float.self)
            for b in 0..<5 {
              let c = ctx.localCoeffs[b]
              var z1 = ctx.states[ch][b].z1
              var z2 = ctx.states[ch][b].z2
              for i in 0..<frameCount {
                let x = samples[i]
                let y = c.b0 * x + z1
                z1 = c.b1 * x - c.a1 * y + z2
                z2 = c.b2 * x - c.a2 * y
                samples[i] = y
              }
              ctx.states[ch][b].z1 = z1
              ctx.states[ch][b].z2 = z2
            }
            if gain != 1.0 {
              for i in 0..<frameCount {
                samples[i] = max(-1.0, min(1.0, samples[i] * gain))
              }
            }
          }
        }
      )

      var tap: Unmanaged<MTAudioProcessingTap>?
      let err = MTAudioProcessingTapCreate(
        kCFAllocatorDefault,
        &callbacks,
        kMTAudioProcessingTapCreationFlag_PostEffects,
        &tap
      )
      guard err == noErr, let createdTap = tap?.takeRetainedValue() else { return }

      let params = AVMutableAudioMixInputParameters(track: track)
      params.audioTapProcessor = createdTap
      let mix = AVMutableAudioMix()
      mix.inputParameters = [params]
      DispatchQueue.main.async {
        item.audioMix = mix
      }
    }

    if #available(iOS 15.0, *) {
      Task {
        if let tracks = try? await asset.loadTracks(withMediaType: .audio),
           let first = tracks.first {
          attachForTrack(first)
        }
      }
    } else {
      asset.loadValuesAsynchronously(forKeys: ["tracks"]) {
        if let first = asset.tracks(withMediaType: .audio).first {
          attachForTrack(first)
        }
      }
    }
  }
}

extension AVPlayer {
  @objc fileprivate func khang_replaceCurrentItem(with item: AVPlayerItem?) {
    khang_replaceCurrentItem(with: item)
    if let item = item {
      NativeAudioEqualizer.shared.attachTap(to: item)
    }
  }
}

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

// MARK: - AppDelegate

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    NativeAudioEqualizer.shared.installPlayerHook()
    do {
      let session = AVAudioSession.sharedInstance()
      try session.setCategory(.playback, mode: .default)
      try session.setActive(true)
    } catch {}
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)

    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "KhangNativeAudio") {
      let eqChannel = FlutterMethodChannel(
        name: "khang_music/native_eq",
        binaryMessenger: registrar.messenger()
      )
      eqChannel.setMethodCallHandler { call, result in
        switch call.method {
        case "setEqEnabled":
          let enabled = (call.arguments as? Bool) ?? false
          NativeAudioEqualizer.shared.setEnabled(enabled)
          result(nil)
        case "setBandGains":
          if let gains = call.arguments as? [Double] {
            NativeAudioEqualizer.shared.setBandGains(gains)
          }
          result(nil)
        case "setEqualizer":
          if let args = call.arguments as? [String: Any] {
            if let enabled = args["enabled"] as? Bool {
              NativeAudioEqualizer.shared.setEnabled(enabled)
            }
            if let gains = args["bands"] as? [Double] {
              NativeAudioEqualizer.shared.setBandGains(gains)
            }
          }
          result(nil)
        default:
          result(FlutterMethodNotImplemented)
        }
      }

      registrar.register(
        AirPlayPickerViewFactory(),
        withId: "khang_music/airplay_picker"
      )
    }
  }
}
