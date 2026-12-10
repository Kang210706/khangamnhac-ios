import AVFoundation
import AVKit
import Flutter
import MediaPlayer
import MediaToolbox
import ObjectiveC.runtime
import UIKit
import os.lock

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

// MARK: - Native iOS Real-Time DSP Engine (MTAudioProcessingTap)

private enum KhangReverbMode: Int {
  case room = 0
  case hall = 1
  case plate = 2
}

private struct KhangDspParams {
  var eqEnabled: Bool = false
  var eqBands: (Double, Double, Double, Double, Double, Double, Double, Double, Double, Double) = (
    0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0
  )
  var reverbEnabled: Bool = false
  var reverbMode: KhangReverbMode = .room
  var bassBoost: Int = 0 // 0..1000
  var audio8DEnabled: Bool = false
  var loudnessGainMb: Int = 0 // 0..600
  var generation: Int = 0

  var hasAnyActive: Bool {
    return eqEnabled || reverbEnabled || bassBoost > 0 || audio8DEnabled || loudnessGainMb > 0
  }

  func band(_ i: Int) -> Double {
    switch i {
    case 0: return eqBands.0
    case 1: return eqBands.1
    case 2: return eqBands.2
    case 3: return eqBands.3
    case 4: return eqBands.4
    case 5: return eqBands.5
    case 6: return eqBands.6
    case 7: return eqBands.7
    case 8: return eqBands.8
    case 9: return eqBands.9
    default: return 0.0
    }
  }
}

private final class KhangIosDspCenter {
  static let shared = KhangIosDspCenter()
  private var lock = os_unfair_lock_s()
  private var params = KhangDspParams()
  private var tapActiveCount = 0

  private init() {}

  func update(
    eqEnabled: Bool,
    eqBands: [Double],
    reverbEnabled: Bool,
    reverbMode: String,
    bassBoost: Int,
    audio8DEnabled: Bool,
    loudnessGainMb: Int
  ) -> [String: Any] {
    func clamped(_ idx: Int) -> Double {
      let raw = idx < eqBands.count ? eqBands[idx] : 0.0
      return max(-12.0, min(12.0, raw))
    }
    let mode: KhangReverbMode
    switch reverbMode {
    case "hall": mode = .hall
    case "plate": mode = .plate
    default: mode = .room
    }

    os_unfair_lock_lock(&lock)
    params.eqEnabled = eqEnabled
    params.eqBands = (
      clamped(0), clamped(1), clamped(2), clamped(3), clamped(4),
      clamped(5), clamped(6), clamped(7), clamped(8), clamped(9)
    )
    params.reverbEnabled = reverbEnabled
    params.reverbMode = mode
    params.bassBoost = max(0, min(1000, bassBoost))
    params.audio8DEnabled = audio8DEnabled
    params.loudnessGainMb = max(0, min(600, loudnessGainMb))
    params.generation &+= 1
    let active = tapActiveCount > 0
    os_unfair_lock_unlock(&lock)

    return [
      "ok": true,
      "attached": active,
      "eqActive": eqEnabled,
      "reverbActive": reverbEnabled || audio8DEnabled,
      "bassActive": bassBoost > 0,
      "loudnessActive": loudnessGainMb > 0,
      "audio8DLfoActive": audio8DEnabled,
    ]
  }

  func reset() {
    os_unfair_lock_lock(&lock)
    params = KhangDspParams()
    params.generation &+= 1
    os_unfair_lock_unlock(&lock)
  }

  var hasAnyActive: Bool {
    os_unfair_lock_lock(&lock)
    let active = params.hasAnyActive
    os_unfair_lock_unlock(&lock)
    return active
  }

  func trySnapshot() -> KhangDspParams? {
    guard os_unfair_lock_trylock(&lock) else { return nil }
    let copy = params
    os_unfair_lock_unlock(&lock)
    return copy
  }

  func incrementTapCount() {
    os_unfair_lock_lock(&lock)
    tapActiveCount += 1
    os_unfair_lock_unlock(&lock)
  }

  func decrementTapCount() {
    os_unfair_lock_lock(&lock)
    tapActiveCount = max(0, tapActiveCount - 1)
    os_unfair_lock_unlock(&lock)
  }
}

private struct BiquadFilter {
  var b0: Double = 1.0
  var b1: Double = 0.0
  var b2: Double = 0.0
  var a1: Double = 0.0
  var a2: Double = 0.0
  var x1: Double = 0.0
  var x2: Double = 0.0
  var y1: Double = 0.0
  var y2: Double = 0.0

  mutating func setPeaking(freq: Double, gainDb: Double, q: Double, sampleRate: Double) {
    if abs(gainDb) < 0.05 || freq >= sampleRate * 0.48 {
      b0 = 1.0
      b1 = 0.0
      b2 = 0.0
      a1 = 0.0
      a2 = 0.0
      return
    }
    let a = pow(10.0, gainDb / 40.0)
    let w0 = 2.0 * Double.pi * freq / sampleRate
    let alpha = sin(w0) / (2.0 * q)
    let cosW0 = cos(w0)
    let a0 = 1.0 + alpha / a
    b0 = (1.0 + alpha * a) / a0
    b1 = (-2.0 * cosW0) / a0
    b2 = (1.0 - alpha * a) / a0
    a1 = (-2.0 * cosW0) / a0
    a2 = (1.0 - alpha / a) / a0
  }

  mutating func setLowShelf(freq: Double, gainDb: Double, sampleRate: Double) {
    if gainDb <= 0.05 {
      b0 = 1.0
      b1 = 0.0
      b2 = 0.0
      a1 = 0.0
      a2 = 0.0
      return
    }
    let a = pow(10.0, gainDb / 40.0)
    let w0 = 2.0 * Double.pi * freq / sampleRate
    let cosW0 = cos(w0)
    let sinW0 = sin(w0)
    let alpha = sinW0 / 2.0 * sqrt(2.0)
    let twoSqrtAAlpha = 2.0 * sqrt(a) * alpha
    let a0 = (a + 1.0) + (a - 1.0) * cosW0 + twoSqrtAAlpha
    b0 = (a * ((a + 1.0) - (a - 1.0) * cosW0 + twoSqrtAAlpha)) / a0
    b1 = (2.0 * a * ((a - 1.0) - (a + 1.0) * cosW0)) / a0
    b2 = (a * ((a + 1.0) - (a - 1.0) * cosW0 - twoSqrtAAlpha)) / a0
    a1 = (-2.0 * ((a - 1.0) + (a + 1.0) * cosW0)) / a0
    a2 = ((a + 1.0) + (a - 1.0) * cosW0 - twoSqrtAAlpha) / a0
  }

  @inline(__always)
  mutating func process(_ x: Double) -> Double {
    let y = b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
    x2 = x1
    x1 = x
    y2 = y1
    y1 = y
    return y
  }
}

private final class CombFilter {
  private var buffer: [Float]
  private var index: Int = 0
  private var filterStore: Float = 0.0
  var feedback: Float = 0.72
  var damp1: Float = 0.25
  var damp2: Float = 0.75

  init(size: Int) {
    buffer = [Float](repeating: 0.0, count: max(64, size))
  }

  @inline(__always)
  func process(_ input: Float) -> Float {
    let output = buffer[index]
    filterStore = output * damp2 + filterStore * damp1
    buffer[index] = input + filterStore * feedback
    index += 1
    if index >= buffer.count { index = 0 }
    return output
  }
}

private final class AllpassFilter {
  private var buffer: [Float]
  private var index: Int = 0

  init(size: Int) {
    buffer = [Float](repeating: 0.0, count: max(32, size))
  }

  @inline(__always)
  func process(_ input: Float) -> Float {
    let bufOut = buffer[index]
    let output = -input + bufOut
    buffer[index] = input + bufOut * 0.5
    index += 1
    if index >= buffer.count { index = 0 }
    return output
  }
}

private final class KhangIosDspProcessor {
  private static let eqFreqs: [Double] = [
    32.0, 64.0, 125.0, 250.0, 500.0, 1000.0, 2000.0, 4000.0, 8000.0, 16000.0,
  ]

  var sampleRate: Double = 44100.0
  var channels: Int = 2
  var isFloat: Bool = true
  var isNonInterleaved: Bool = true

  private var eqLeft: [BiquadFilter] = Array(repeating: BiquadFilter(), count: 10)
  private var eqRight: [BiquadFilter] = Array(repeating: BiquadFilter(), count: 10)
  private var bassLeft = BiquadFilter()
  private var bassRight = BiquadFilter()

  private var combsL: [CombFilter] = []
  private var combsR: [CombFilter] = []
  private var allpassesL: [AllpassFilter] = []
  private var allpassesR: [AllpassFilter] = []

  private var lastGeneration: Int = -1
  private var cachedParams = KhangDspParams()
  private var lfoPhase: Double = 0.0

  func prepare(sampleRate: Double, channels: Int, isFloat: Bool, isNonInterleaved: Bool) {
    self.sampleRate = max(8000.0, sampleRate)
    self.channels = max(1, channels)
    self.isFloat = isFloat
    self.isNonInterleaved = isNonInterleaved

    let scale = self.sampleRate / 44100.0
    let combTuningL = [1116, 1188, 1277, 1356]
    let combTuningR = [1139, 1211, 1300, 1379]
    let apTuningL = [556, 441]
    let apTuningR = [579, 464]

    combsL = combTuningL.map { CombFilter(size: Int(Double($0) * scale)) }
    combsR = combTuningR.map { CombFilter(size: Int(Double($0) * scale)) }
    allpassesL = apTuningL.map { AllpassFilter(size: Int(Double($0) * scale)) }
    allpassesR = apTuningR.map { AllpassFilter(size: Int(Double($0) * scale)) }
    lastGeneration = -1
  }

  private func syncIfNeeded(_ p: KhangDspParams) {
    if p.generation == lastGeneration { return }
    lastGeneration = p.generation
    cachedParams = p

    for i in 0..<10 {
      let gain = p.eqEnabled ? p.band(i) : 0.0
      eqLeft[i].setPeaking(freq: Self.eqFreqs[i], gainDb: gain, q: 1.41, sampleRate: sampleRate)
      eqRight[i].setPeaking(freq: Self.eqFreqs[i], gainDb: gain, q: 1.41, sampleRate: sampleRate)
    }

    let bassDb = (Double(p.bassBoost) / 1000.0) * 12.0
    bassLeft.setLowShelf(freq: 100.0, gainDb: bassDb, sampleRate: sampleRate)
    bassRight.setLowShelf(freq: 100.0, gainDb: bassDb, sampleRate: sampleRate)

    let feedback: Float
    let damp: Float
    switch p.reverbMode {
    case .hall:
      feedback = 0.89
      damp = 0.16
    case .plate:
      feedback = 0.84
      damp = 0.08
    case .room:
      feedback = p.reverbEnabled ? 0.78 : 0.60
      damp = 0.25
    }
    for c in combsL {
      c.feedback = feedback
      c.damp1 = damp
      c.damp2 = 1.0 - damp
    }
    for c in combsR {
      c.feedback = feedback
      c.damp1 = damp
      c.damp2 = 1.0 - damp
    }
  }

  func processBufferList(_ bufferList: UnsafeMutablePointer<AudioBufferList>, frameCount: Int) {
    if !isFloat || frameCount <= 0 { return }
    if let next = KhangIosDspCenter.shared.trySnapshot() {
      syncIfNeeded(next)
    }
    let p = cachedParams
    if !p.hasAnyActive { return }

    let abl = UnsafeMutableAudioBufferListPointer(bufferList)
    guard abl.count > 0 else { return }

    let preamp = Float(pow(10.0, (Double(p.loudnessGainMb) / 100.0) / 20.0))
    let useReverb = p.reverbEnabled || p.audio8DEnabled
    let wetMix: Float
    if p.reverbEnabled {
      switch p.reverbMode {
      case .hall: wetMix = 0.62
      case .plate: wetMix = 0.52
      case .room: wetMix = 0.38
      }
    } else if p.audio8DEnabled {
      wetMix = 0.24
    } else {
      wetMix = 0.0
    }
    let dryMix: Float = 1.0 - wetMix * 0.40
    let lfoStep = (2.0 * Double.pi * 0.16) / sampleRate

    if isNonInterleaved && abl.count >= 2,
       let ptrL = abl[0].mData?.assumingMemoryBound(to: Float.self),
       let ptrR = abl[1].mData?.assumingMemoryBound(to: Float.self) {
      for i in 0..<frameCount {
        var l = Double(ptrL[i])
        var r = Double(ptrR[i])

        if p.eqEnabled {
          for b in 0..<10 {
            l = eqLeft[b].process(l)
            r = eqRight[b].process(r)
          }
        }
        if p.bassBoost > 0 {
          l = bassLeft.process(l)
          r = bassRight.process(r)
        }

        var fl = Float(l) * preamp
        var fr = Float(r) * preamp

        if useReverb && combsL.count == 4 && allpassesL.count == 2 {
          let monoIn = (fl + fr) * 0.22
          var revL: Float = 0.0
          var revR: Float = 0.0
          for idx in 0..<4 {
            revL += combsL[idx].process(monoIn)
            revR += combsR[idx].process(monoIn)
          }
          revL = allpassesL[1].process(allpassesL[0].process(revL))
          revR = allpassesR[1].process(allpassesR[0].process(revR))
          fl = fl * dryMix + revL * wetMix
          fr = fr * dryMix + revR * wetMix
        }

        if p.audio8DEnabled {
          let pan = 0.5 + 0.48 * sin(lfoPhase)
          let gainL = Float(cos(pan * Double.pi * 0.5) * 1.32)
          let gainR = Float(sin(pan * Double.pi * 0.5) * 1.32)
          fl *= gainL
          fr *= gainR
          lfoPhase += lfoStep
          if lfoPhase >= 2.0 * Double.pi { lfoPhase -= 2.0 * Double.pi }
        }

        ptrL[i] = tanhf(fl)
        ptrR[i] = tanhf(fr)
      }
    } else if !isNonInterleaved && abl.count == 1 && channels >= 2,
              let ptr = abl[0].mData?.assumingMemoryBound(to: Float.self) {
      let stride = channels
      for i in 0..<frameCount {
        let base = i * stride
        var l = Double(ptr[base])
        var r = Double(ptr[base + 1])

        if p.eqEnabled {
          for b in 0..<10 {
            l = eqLeft[b].process(l)
            r = eqRight[b].process(r)
          }
        }
        if p.bassBoost > 0 {
          l = bassLeft.process(l)
          r = bassRight.process(r)
        }

        var fl = Float(l) * preamp
        var fr = Float(r) * preamp

        if useReverb && combsL.count == 4 && allpassesL.count == 2 {
          let monoIn = (fl + fr) * 0.22
          var revL: Float = 0.0
          var revR: Float = 0.0
          for idx in 0..<4 {
            revL += combsL[idx].process(monoIn)
            revR += combsR[idx].process(monoIn)
          }
          revL = allpassesL[1].process(allpassesL[0].process(revL))
          revR = allpassesR[1].process(allpassesR[0].process(revR))
          fl = fl * dryMix + revL * wetMix
          fr = fr * dryMix + revR * wetMix
        }

        if p.audio8DEnabled {
          let pan = 0.5 + 0.48 * sin(lfoPhase)
          let gainL = Float(cos(pan * Double.pi * 0.5) * 1.32)
          let gainR = Float(sin(pan * Double.pi * 0.5) * 1.32)
          fl *= gainL
          fr *= gainR
          lfoPhase += lfoStep
          if lfoPhase >= 2.0 * Double.pi { lfoPhase -= 2.0 * Double.pi }
        }

        ptr[base] = tanhf(fl)
        ptr[base + 1] = tanhf(fr)
      }
    } else if let ptr = abl[0].mData?.assumingMemoryBound(to: Float.self) {
      for i in 0..<frameCount {
        var m = Double(ptr[i])
        if p.eqEnabled {
          for b in 0..<10 { m = eqLeft[b].process(m) }
        }
        if p.bassBoost > 0 { m = bassLeft.process(m) }
        var fm = Float(m) * preamp
        if useReverb && combsL.count == 4 && allpassesL.count == 2 {
          let monoIn = fm * 0.22
          var rev: Float = 0.0
          for idx in 0..<4 { rev += combsL[idx].process(monoIn) }
          rev = allpassesL[1].process(allpassesL[0].process(rev))
          fm = fm * dryMix + rev * wetMix
        }
        ptr[i] = tanhf(fm)
      }
    }
  }
}

private final class KhangTapContext {
  let processor = KhangIosDspProcessor()
}

private let khangTapInit: MTAudioProcessingTapInitCallback = { tap, clientInfo, tapStorageOut in
  tapStorageOut.pointee = clientInfo
  KhangIosDspCenter.shared.incrementTapCount()
}

private let khangTapFinalize: MTAudioProcessingTapFinalizeCallback = { tap in
  let storage = MTAudioProcessingTapGetStorage(tap)
  Unmanaged<KhangTapContext>.fromOpaque(storage).release()
  KhangIosDspCenter.shared.decrementTapCount()
}

private let khangTapPrepare: MTAudioProcessingTapPrepareCallback = { tap, _, processingFormat in
  let ctx = Unmanaged<KhangTapContext>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
  let asbd = processingFormat.pointee
  let isFloat = (asbd.mFormatFlags & kAudioFormatFlagIsFloat) != 0
  let isNonInterleaved = (asbd.mFormatFlags & kAudioFormatFlagIsNonInterleaved) != 0
  ctx.processor.prepare(
    sampleRate: asbd.mSampleRate,
    channels: Int(asbd.mChannelsPerFrame),
    isFloat: isFloat,
    isNonInterleaved: isNonInterleaved
  )
}

private let khangTapUnprepare: MTAudioProcessingTapUnprepareCallback = { _ in }

private let khangTapProcess: MTAudioProcessingTapProcessCallback = {
  tap, numberFrames, _, bufferListInOut, numberFramesOut, flagsOut in
  var timeRange = CMTimeRange.zero
  let status = MTAudioProcessingTapGetSourceAudio(
    tap,
    numberFrames,
    bufferListInOut,
    flagsOut,
    &timeRange,
    numberFramesOut
  )
  guard status == noErr else { return }
  let ctx = Unmanaged<KhangTapContext>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
  ctx.processor.processBufferList(bufferListInOut, frameCount: Int(numberFramesOut.pointee))
}

private var khangPlayerObserverKey: UInt8 = 0
private var khangSwizzledOnce: Bool = false
private weak var khangLatestPlayerItem: AVPlayerItem?

private final class KhangItemTapInstaller: NSObject {
  private var statusObs: NSKeyValueObservation?
  private var attached = false

  init(item: AVPlayerItem) {
    super.init()
    if item.status == .readyToPlay {
      loadAndInstallTap(on: item)
      return
    }
    statusObs = item.observe(\.status, options: [.new]) { [weak self] playerItem, _ in
      guard let self = self, !self.attached else { return }
      if playerItem.status == .readyToPlay {
        self.loadAndInstallTap(on: playerItem)
      }
    }
  }

  private func loadAndInstallTap(on item: AVPlayerItem) {
    guard !attached, item.audioMix == nil else { return }
    guard KhangIosDspCenter.shared.hasAnyActive else { return }
    if let directTrack = item.tracks
      .compactMap({ $0.assetTrack })
      .first(where: { $0.mediaType == .audio }) {
      attached = true
      statusObs = nil
      installTap(on: item, track: directTrack)
      return
    }
    let asset = item.asset
    asset.loadValuesAsynchronously(forKeys: ["tracks"]) { [weak self, weak item] in
      DispatchQueue.main.async {
        guard let self = self, let item = item, !self.attached, item.audioMix == nil else {
          return
        }
        var err: NSError?
        if asset.statusOfValue(forKey: "tracks", error: &err) == .loaded,
           let track = asset.tracks(withMediaType: .audio).first {
          self.attached = true
          self.statusObs = nil
          self.installTap(on: item, track: track)
        }
      }
    }
  }

  private func installTap(on item: AVPlayerItem, track: AVAssetTrack) {

    let context = KhangTapContext()
    var callbacks = MTAudioProcessingTapCallbacks(
      version: kMTAudioProcessingTapCallbacksVersion_0,
      clientInfo: UnsafeMutableRawPointer(Unmanaged.passRetained(context).toOpaque()),
      init: khangTapInit,
      finalize: khangTapFinalize,
      prepare: khangTapPrepare,
      unprepare: khangTapUnprepare,
      process: khangTapProcess
    )

    var tap: MTAudioProcessingTap?
    let err = MTAudioProcessingTapCreate(
      kCFAllocatorDefault,
      &callbacks,
      kMTAudioProcessingTapCreationFlag_PostEffects,
      &tap
    )
    guard err == noErr, let createdTap = tap else {
      Unmanaged<KhangTapContext>.passUnretained(context).release()
      return
    }

    let params = AVMutableAudioMixInputParameters(track: track)
    params.audioTapProcessor = createdTap
    let mix = AVMutableAudioMix()
    mix.inputParameters = [params]
    item.audioMix = mix
  }
}

private func khangAttachItemTapObserver(_ item: AVPlayerItem?) {
  guard let item = item else { return }
  khangLatestPlayerItem = item
  guard KhangIosDspCenter.shared.hasAnyActive else { return }
  if objc_getAssociatedObject(item, &khangPlayerObserverKey) != nil { return }
  let installer = KhangItemTapInstaller(item: item)
  objc_setAssociatedObject(
    item,
    &khangPlayerObserverKey,
    installer,
    .OBJC_ASSOCIATION_RETAIN_NONATOMIC
  )
}

extension AVPlayer {
  @objc dynamic func khang_replaceCurrentItem(with item: AVPlayerItem?) {
    khang_replaceCurrentItem(with: item)
    if let item = item {
      DispatchQueue.main.async {
        khangAttachItemTapObserver(item)
      }
    }
  }

  @objc dynamic func khang_play() {
    khang_play()
    if let item = self.currentItem {
      DispatchQueue.main.async {
        khangAttachItemTapObserver(item)
      }
    }
  }
}

extension AVQueuePlayer {
  @objc dynamic func khang_insertItem(_ item: AVPlayerItem, after afterItem: AVPlayerItem?) {
    khang_insertItem(item, after: afterItem)
    DispatchQueue.main.async {
      khangAttachItemTapObserver(item)
    }
  }
}

private func installKhangPlayerDspSwizzling() {
  guard !khangSwizzledOnce else { return }
  khangSwizzledOnce = true

  if let orig = class_getInstanceMethod(AVPlayer.self, #selector(AVPlayer.replaceCurrentItem(with:))),
     let swizzled = class_getInstanceMethod(AVPlayer.self, #selector(AVPlayer.khang_replaceCurrentItem(with:))) {
    method_exchangeImplementations(orig, swizzled)
  }

  if let origPlay = class_getInstanceMethod(AVPlayer.self, #selector(AVPlayer.play)),
     let swizzledPlay = class_getInstanceMethod(AVPlayer.self, #selector(AVPlayer.khang_play)) {
    method_exchangeImplementations(origPlay, swizzledPlay)
  }

  if let origQ = class_getInstanceMethod(AVQueuePlayer.self, #selector(AVQueuePlayer.insert(_:after:))),
     let swizzledQ = class_getInstanceMethod(AVQueuePlayer.self, #selector(AVQueuePlayer.khang_insertItem(_:after:))) {
    method_exchangeImplementations(origQ, swizzledQ)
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
    installKhangPlayerDspSwizzling()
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
      let dspChannel = FlutterMethodChannel(
        name: "khang_music/dsp",
        binaryMessenger: registrar.messenger()
      )
      dspChannel.setMethodCallHandler { call, result in
        switch call.method {
        case "applyDsp":
          let args = (call.arguments as? [String: Any]) ?? [:]
          let eqEnabled = args["eqEnabled"] as? Bool ?? false
          let eqBands = (args["eqBands"] as? [NSNumber])?.map { $0.doubleValue }
            ?? Array(repeating: 0.0, count: 10)
          let reverbEnabled = args["reverbEnabled"] as? Bool ?? false
          let reverbMode = args["reverbMode"] as? String ?? "room"
          let bassBoost = (args["bassBoost"] as? NSNumber)?.intValue ?? 0
          let audio8DEnabled = args["audio8DEnabled"] as? Bool ?? false
          let loudnessGainMb = (args["loudnessGainMb"] as? NSNumber)?.intValue ?? 0
          let status = KhangIosDspCenter.shared.update(
            eqEnabled: eqEnabled,
            eqBands: eqBands,
            reverbEnabled: reverbEnabled,
            reverbMode: reverbMode,
            bassBoost: bassBoost,
            audio8DEnabled: audio8DEnabled,
            loudnessGainMb: loudnessGainMb
          )
          if KhangIosDspCenter.shared.hasAnyActive {
            DispatchQueue.main.async {
              khangAttachItemTapObserver(khangLatestPlayerItem)
            }
          }
          result(status)
        case "release":
          KhangIosDspCenter.shared.reset()
          result(true)
        default:
          result(FlutterMethodNotImplemented)
        }
      }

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
