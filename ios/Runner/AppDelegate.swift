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

// MARK: - Native iOS Real-Time DSP Engine (Zero-Allocation RT-Safe MTAudioProcessingTap)

private struct KhangDspSnapshot {
  var b0: Float = 0.0
  var b1: Float = 0.0
  var b2: Float = 0.0
  var b3: Float = 0.0
  var b4: Float = 0.0
  var b5: Float = 0.0
  var b6: Float = 0.0
  var b7: Float = 0.0
  var b8: Float = 0.0
  var b9: Float = 0.0
  var eqEnabled: Bool = false
  var reverbEnabled: Bool = false
  var reverbModeCode: Int32 = 0 // 0=room, 1=hall, 2=plate
  var bassBoostNorm: Float = 0.0
  var audio8DEnabled: Bool = false
  var preampLinear: Float = 1.0
  var generation: Int32 = 0
  var hasAnyActive: Bool = false

  @inline(__always)
  func band(_ idx: Int) -> Float {
    switch idx {
    case 0: return b0
    case 1: return b1
    case 2: return b2
    case 3: return b3
    case 4: return b4
    case 5: return b5
    case 6: return b6
    case 7: return b7
    case 8: return b8
    default: return b9
    }
  }
}

private func khangIsHlsItem(_ item: AVPlayerItem) -> Bool {
  guard let urlAsset = item.asset as? AVURLAsset else { return false }
  let url = urlAsset.url
  let ext = url.pathExtension.lowercased()
  let path = url.path.lowercased()
  return ext == "m3u8" || path.contains("/hls") || url.absoluteString.lowercased().contains(".m3u8")
}

private final class KhangIosDspCenter {
  static let shared = KhangIosDspCenter()
  private var lock = os_unfair_lock_s()
  private var snapshotState = KhangDspSnapshot()
  private var tapActiveCount: Int = 0
  private var processedFrames: Int64 = 0
  private var hlsSkipped: Bool = false
  private weak var currentItem: AVPlayerItem?
  private weak var currentPlayer: AVPlayer?
  private weak var standbyCandidatePlayer: AVPlayer?

  private init() {}

  func setActivePlayer(_ player: AVPlayer, item: AVPlayerItem?) {
    os_unfair_lock_lock(&lock)
    currentPlayer = player
    if let item = item {
      currentItem = item
    } else if let live = player.currentItem {
      currentItem = live
    }
    if standbyCandidatePlayer === player {
      standbyCandidatePlayer = nil
    }
    os_unfair_lock_unlock(&lock)
  }

  func setStandbyPlayer(_ player: AVPlayer, item: AVPlayerItem?) {
    os_unfair_lock_lock(&lock)
    if item != nil {
      standbyCandidatePlayer = player
    } else if standbyCandidatePlayer === player {
      standbyCandidatePlayer = nil
    }
    os_unfair_lock_unlock(&lock)
  }

  func setCurrentItem(_ item: AVPlayerItem?) {
    os_unfair_lock_lock(&lock)
    currentItem = item
    os_unfair_lock_unlock(&lock)
  }

  func setCurrentItemIfActive(_ item: AVPlayerItem?, player: AVPlayer) {
    os_unfair_lock_lock(&lock)
    if currentPlayer == nil || currentPlayer === player {
      currentPlayer = player
      currentItem = item
    }
    os_unfair_lock_unlock(&lock)
  }

  func shouldTreatAsMutedStandby(_ player: AVPlayer) -> Bool {
    os_unfair_lock_lock(&lock)
    let isStandby = player.volume == 0.0 &&
      currentPlayer != nil &&
      currentPlayer !== player
    os_unfair_lock_unlock(&lock)
    return isStandby
  }

  func currentPlayerSnapshot() -> AVPlayer? {
    os_unfair_lock_lock(&lock)
    let player = currentPlayer
    os_unfair_lock_unlock(&lock)
    return player
  }

  func setHlsSkipped(_ skipped: Bool) {
    os_unfair_lock_lock(&lock)
    hlsSkipped = skipped
    os_unfair_lock_unlock(&lock)
  }

  func update(
    eqEnabled: Bool,
    eqBands: [Double],
    reverbEnabled: Bool,
    reverbMode: String,
    bassBoost: Int,
    audio8DEnabled: Bool,
    loudnessGainMb: Int
  ) -> [String: Any] {
    func clampBand(_ idx: Int) -> Float {
      let raw = idx < eqBands.count ? eqBands[idx] : 0.0
      return Float(max(-12.0, min(12.0, raw)))
    }

    let clampedBass = max(0, min(1000, bassBoost))
    let clampedLoud = max(0, min(600, loudnessGainMb))
    let modeCode: Int32 = reverbMode == "hall" ? 1 : (reverbMode == "plate" ? 2 : 0)
    let activeNow = eqEnabled || reverbEnabled || clampedBass > 0 || audio8DEnabled || clampedLoud > 0

    os_unfair_lock_lock(&lock)
    if (currentPlayer?.rate ?? 0) == 0,
       let candidate = standbyCandidatePlayer,
       candidate.rate > 0,
       candidate.volume > 0 {
      currentPlayer = candidate
      currentItem = candidate.currentItem
      standbyCandidatePlayer = nil
    } else if let player = currentPlayer, let liveItem = player.currentItem {
      currentItem = liveItem
    }
    let isHls = currentItem.map { khangIsHlsItem($0) } ?? false
    hlsSkipped = isHls
    snapshotState.b0 = clampBand(0)
    snapshotState.b1 = clampBand(1)
    snapshotState.b2 = clampBand(2)
    snapshotState.b3 = clampBand(3)
    snapshotState.b4 = clampBand(4)
    snapshotState.b5 = clampBand(5)
    snapshotState.b6 = clampBand(6)
    snapshotState.b7 = clampBand(7)
    snapshotState.b8 = clampBand(8)
    snapshotState.b9 = clampBand(9)
    snapshotState.eqEnabled = eqEnabled
    snapshotState.reverbEnabled = reverbEnabled
    snapshotState.reverbModeCode = modeCode
    snapshotState.bassBoostNorm = Float(clampedBass) / 1000.0
    snapshotState.audio8DEnabled = audio8DEnabled
    snapshotState.preampLinear = Float(pow(10.0, (Double(clampedLoud) / 100.0) / 20.0))
    snapshotState.hasAnyActive = activeNow
    snapshotState.generation &+= 1
    let attached = !isHls && tapActiveCount > 0
    let frames = processedFrames
    let itemToAttach = (activeNow && !isHls) ? currentItem : nil
    os_unfair_lock_unlock(&lock)

    if let item = itemToAttach {
      DispatchQueue.main.async {
        khangAttachItemTapObserver(item, forceInstallNow: true)
      }
    }

    return [
      "ok": true,
      "attached": attached,
      "hlsSkipped": isHls,
      "tapFrames": frames,
      "eqActive": eqEnabled,
      "reverbActive": reverbEnabled,
      "bassActive": clampedBass > 0,
      "loudnessActive": clampedLoud > 0,
      "audio8DLfoActive": audio8DEnabled,
    ]
  }

  func reset() {
    os_unfair_lock_lock(&lock)
    snapshotState = KhangDspSnapshot()
    snapshotState.generation &+= 1
    os_unfair_lock_unlock(&lock)
  }

  @inline(__always)
  func trySnapshot(fallback: KhangDspSnapshot) -> KhangDspSnapshot {
    if os_unfair_lock_trylock(&lock) {
      let copy = snapshotState
      os_unfair_lock_unlock(&lock)
      return copy
    }
    return fallback
  }

  func isAnyEffectActive() -> Bool {
    os_unfair_lock_lock(&lock)
    let active = snapshotState.hasAnyActive
    os_unfair_lock_unlock(&lock)
    return active
  }

  func recordProcessedFrames(_ count: Int) {
    if count <= 0 { return }
    if os_unfair_lock_trylock(&lock) {
      processedFrames &+= Int64(count)
      os_unfair_lock_unlock(&lock)
    }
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
  var feedback: Float = 0.78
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
  var isSignedInt16: Bool = false
  var isSignedInt32: Bool = false
  var isNonInterleaved: Bool = true

  private var eqLeft: [BiquadFilter] = Array(repeating: BiquadFilter(), count: 10)
  private var eqRight: [BiquadFilter] = Array(repeating: BiquadFilter(), count: 10)
  private var bassLeft = BiquadFilter()
  private var bassRight = BiquadFilter()

  private var combsL: [CombFilter] = []
  private var combsR: [CombFilter] = []
  private var allpassesL: [AllpassFilter] = []
  private var allpassesR: [AllpassFilter] = []

  private var lastGeneration: Int32 = -1
  private var cachedSnapshot = KhangDspSnapshot()
  private var lfoPhase: Double = 0.0

  func prepare(
    sampleRate: Double,
    channels: Int,
    isFloat: Bool,
    isSignedInt16: Bool,
    isSignedInt32: Bool,
    isNonInterleaved: Bool
  ) {
    self.sampleRate = max(8000.0, sampleRate)
    self.channels = max(1, channels)
    self.isFloat = isFloat
    self.isSignedInt16 = isSignedInt16
    self.isSignedInt32 = isSignedInt32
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

  @inline(__always)
  private func softLimit(_ x: Float) -> Float {
    let ax = abs(x)
    if ax <= 0.95 { return x }
    let excess = ax - 0.95
    let limited = 0.95 + (0.05 * excess) / (0.05 + excess)
    return x < 0 ? -limited : limited
  }

  @inline(__always)
  private func syncIfNeeded(_ p: KhangDspSnapshot) {
    if p.generation == lastGeneration { return }
    lastGeneration = p.generation
    cachedSnapshot = p

    for i in 0..<10 {
      let gain = p.eqEnabled ? Double(p.band(i)) : 0.0
      eqLeft[i].setPeaking(freq: Self.eqFreqs[i], gainDb: gain, q: 1.41, sampleRate: sampleRate)
      eqRight[i].setPeaking(freq: Self.eqFreqs[i], gainDb: gain, q: 1.41, sampleRate: sampleRate)
    }

    let bassDb = Double(p.bassBoostNorm) * 12.0
    bassLeft.setLowShelf(freq: 100.0, gainDb: bassDb, sampleRate: sampleRate)
    bassRight.setLowShelf(freq: 100.0, gainDb: bassDb, sampleRate: sampleRate)

    let feedback: Float
    let damp: Float
    switch p.reverbModeCode {
    case 1: // hall
      feedback = 0.89
      damp = 0.16
    case 2: // plate
      feedback = 0.84
      damp = 0.08
    default: // room
      feedback = 0.78
      damp = 0.24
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

  @inline(__always)
  private func processStereoSample(
    _ leftIn: Double,
    _ rightIn: Double,
    p: KhangDspSnapshot,
    preamp: Float,
    useReverb: Bool,
    wetMix: Float,
    dryMix: Float,
    lfoStep: Double,
    hasBass: Bool
  ) -> (Float, Float) {
    var l = leftIn
    var r = rightIn

    if p.eqEnabled {
      for b in 0..<10 {
        l = eqLeft[b].process(l)
        r = eqRight[b].process(r)
      }
    }
    if hasBass {
      l = bassLeft.process(l)
      r = bassRight.process(r)
    }

    var fl = Float(l) * preamp
    var fr = Float(r) * preamp

    if useReverb && combsL.count == 4 && allpassesL.count == 2 {
      let monoIn = (fl + fr) * 0.08
      var revL: Float = 0.0
      var revR: Float = 0.0
      for idx in 0..<4 {
        revL += combsL[idx].process(monoIn)
        revR += combsR[idx].process(monoIn)
      }
      revL = allpassesL[1].process(allpassesL[0].process(revL * 0.25))
      revR = allpassesR[1].process(allpassesR[0].process(revR * 0.25))
      fl = fl * dryMix + revL * wetMix
      fr = fr * dryMix + revR * wetMix
    }

    if p.audio8DEnabled {
      let pan = 0.5 + 0.42 * sin(lfoPhase)
      let gainL = Float(cos(pan * Double.pi * 0.5))
      let gainR = Float(sin(pan * Double.pi * 0.5))
      fl *= gainL
      fr *= gainR
      lfoPhase += lfoStep
      if lfoPhase >= 2.0 * Double.pi { lfoPhase -= 2.0 * Double.pi }
    }

    return (softLimit(fl), softLimit(fr))
  }

  @inline(__always)
  private func processMonoSample(
    _ monoInSample: Double,
    p: KhangDspSnapshot,
    preamp: Float,
    useReverb: Bool,
    wetMix: Float,
    dryMix: Float,
    hasBass: Bool
  ) -> Float {
    var m = monoInSample
    if p.eqEnabled {
      for b in 0..<10 {
        m = eqLeft[b].process(m)
      }
    }
    if hasBass {
      m = bassLeft.process(m)
    }
    var fm = Float(m) * preamp
    if useReverb && combsL.count == 4 && allpassesL.count == 2 {
      let monoIn = fm * 0.16
      var rev: Float = 0.0
      for idx in 0..<4 {
        rev += combsL[idx].process(monoIn)
      }
      rev = allpassesL[1].process(allpassesL[0].process(rev * 0.25))
      fm = fm * dryMix + rev * wetMix
    }
    return softLimit(fm)
  }

  func processBufferList(_ bufferList: UnsafeMutablePointer<AudioBufferList>, frameCount: Int) {
    if (!isFloat && !isSignedInt16 && !isSignedInt32) || frameCount <= 0 { return }
    let p = KhangIosDspCenter.shared.trySnapshot(fallback: cachedSnapshot)
    syncIfNeeded(p)
    if !p.hasAnyActive { return }

    let abl = UnsafeMutableAudioBufferListPointer(bufferList)
    guard abl.count > 0 else { return }
    KhangIosDspCenter.shared.recordProcessedFrames(frameCount)

    let preamp = p.preampLinear
    let useReverb = p.reverbEnabled
    let wetMix: Float
    if p.reverbEnabled {
      switch p.reverbModeCode {
      case 1: wetMix = 0.40
      case 2: wetMix = 0.32
      default: wetMix = 0.24
      }
    } else {
      wetMix = 0.0
    }
    let dryMix: Float = 1.0 - wetMix * 0.25
    let lfoStep = (2.0 * Double.pi * 0.16) / sampleRate
    let hasBass = p.bassBoostNorm > 0.001

    if isFloat {
      if isNonInterleaved && abl.count >= 2,
         let ptrL = abl[0].mData?.assumingMemoryBound(to: Float.self),
         let ptrR = abl[1].mData?.assumingMemoryBound(to: Float.self) {
        for i in 0..<frameCount {
          let (outL, outR) = processStereoSample(
            Double(ptrL[i]), Double(ptrR[i]),
            p: p, preamp: preamp, useReverb: useReverb, wetMix: wetMix, dryMix: dryMix, lfoStep: lfoStep, hasBass: hasBass
          )
          ptrL[i] = outL
          ptrR[i] = outR
        }
      } else if !isNonInterleaved && abl.count == 1 && channels >= 2,
                let ptr = abl[0].mData?.assumingMemoryBound(to: Float.self) {
        let stride = channels
        for i in 0..<frameCount {
          let base = i * stride
          let (outL, outR) = processStereoSample(
            Double(ptr[base]), Double(ptr[base + 1]),
            p: p, preamp: preamp, useReverb: useReverb, wetMix: wetMix, dryMix: dryMix, lfoStep: lfoStep, hasBass: hasBass
          )
          ptr[base] = outL
          ptr[base + 1] = outR
        }
      } else if let ptr = abl[0].mData?.assumingMemoryBound(to: Float.self) {
        for i in 0..<frameCount {
          ptr[i] = processMonoSample(
            Double(ptr[i]),
            p: p, preamp: preamp, useReverb: useReverb, wetMix: wetMix, dryMix: dryMix, hasBass: hasBass
          )
        }
      }
      return
    }

    if isSignedInt32 {
      let invScale32 = 1.0 / 2147483648.0
      @inline(__always) func toInt32(_ v: Float) -> Int32 {
        let clamped = Double(max(-1.0, min(1.0, v)))
        return Int32((clamped * 2147483647.0).rounded())
      }

      if isNonInterleaved && abl.count >= 2,
         let ptrL = abl[0].mData?.assumingMemoryBound(to: Int32.self),
         let ptrR = abl[1].mData?.assumingMemoryBound(to: Int32.self) {
        for i in 0..<frameCount {
          let (outL, outR) = processStereoSample(
            Double(ptrL[i]) * invScale32, Double(ptrR[i]) * invScale32,
            p: p, preamp: preamp, useReverb: useReverb, wetMix: wetMix, dryMix: dryMix, lfoStep: lfoStep, hasBass: hasBass
          )
          ptrL[i] = toInt32(outL)
          ptrR[i] = toInt32(outR)
        }
      } else if !isNonInterleaved && abl.count == 1 && channels >= 2,
                let ptr = abl[0].mData?.assumingMemoryBound(to: Int32.self) {
        let stride = channels
        for i in 0..<frameCount {
          let base = i * stride
          let (outL, outR) = processStereoSample(
            Double(ptr[base]) * invScale32, Double(ptr[base + 1]) * invScale32,
            p: p, preamp: preamp, useReverb: useReverb, wetMix: wetMix, dryMix: dryMix, lfoStep: lfoStep, hasBass: hasBass
          )
          ptr[base] = toInt32(outL)
          ptr[base + 1] = toInt32(outR)
        }
      } else if let ptr = abl[0].mData?.assumingMemoryBound(to: Int32.self) {
        for i in 0..<frameCount {
          ptr[i] = toInt32(
            processMonoSample(
              Double(ptr[i]) * invScale32,
              p: p, preamp: preamp, useReverb: useReverb, wetMix: wetMix, dryMix: dryMix, hasBass: hasBass
            )
          )
        }
      }
      return
    }

    let invScale = 1.0 / 32768.0
    @inline(__always) func toInt16(_ v: Float) -> Int16 {
      let scaled = max(-1.0, min(1.0, v)) * 32767.0
      return Int16(scaled)
    }

    if isNonInterleaved && abl.count >= 2,
       let ptrL = abl[0].mData?.assumingMemoryBound(to: Int16.self),
       let ptrR = abl[1].mData?.assumingMemoryBound(to: Int16.self) {
      for i in 0..<frameCount {
        let (outL, outR) = processStereoSample(
          Double(ptrL[i]) * invScale, Double(ptrR[i]) * invScale,
          p: p, preamp: preamp, useReverb: useReverb, wetMix: wetMix, dryMix: dryMix, lfoStep: lfoStep, hasBass: hasBass
        )
        ptrL[i] = toInt16(outL)
        ptrR[i] = toInt16(outR)
      }
    } else if !isNonInterleaved && abl.count == 1 && channels >= 2,
              let ptr = abl[0].mData?.assumingMemoryBound(to: Int16.self) {
      let stride = channels
      for i in 0..<frameCount {
        let base = i * stride
        let (outL, outR) = processStereoSample(
          Double(ptr[base]) * invScale, Double(ptr[base + 1]) * invScale,
          p: p, preamp: preamp, useReverb: useReverb, wetMix: wetMix, dryMix: dryMix, lfoStep: lfoStep, hasBass: hasBass
        )
        ptr[base] = toInt16(outL)
        ptr[base + 1] = toInt16(outR)
      }
    } else if let ptr = abl[0].mData?.assumingMemoryBound(to: Int16.self) {
      for i in 0..<frameCount {
        ptr[i] = toInt16(
          processMonoSample(
            Double(ptr[i]) * invScale,
            p: p, preamp: preamp, useReverb: useReverb, wetMix: wetMix, dryMix: dryMix, hasBass: hasBass
          )
        )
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
  let isSignedInt = !isFloat && (asbd.mFormatFlags & kAudioFormatFlagIsSignedInteger) != 0
  let isSignedInt16 = isSignedInt && asbd.mBitsPerChannel == 16
  let isSignedInt32 = isSignedInt && asbd.mBitsPerChannel == 32
  let isNonInterleaved = (asbd.mFormatFlags & kAudioFormatFlagIsNonInterleaved) != 0
  ctx.processor.prepare(
    sampleRate: asbd.mSampleRate,
    channels: Int(asbd.mChannelsPerFrame),
    isFloat: isFloat,
    isSignedInt16: isSignedInt16,
    isSignedInt32: isSignedInt32,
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

private var khangAssocLock = os_unfair_lock_s()
private var khangPlayerObserverKey: UInt8 = 0
private var khangPlayerItemObsKey: UInt8 = 0
private var khangSwizzledOnce: Bool = false

private final class KhangItemTapInstaller: NSObject {
  private var lock = os_unfair_lock_s()
  private var statusObs: NSKeyValueObservation?
  private var tracksObs: NSKeyValueObservation?
  private var attached = false
  private var isLoadingTracks = false

  init(item: AVPlayerItem) {
    super.init()
    statusObs = item.observe(\.status, options: [.initial, .new]) { [weak self] playerItem, _ in
      self?.tryInstallTap(on: playerItem)
    }
    tracksObs = item.observe(\.tracks, options: [.initial, .new]) { [weak self] playerItem, _ in
      self?.tryInstallTap(on: playerItem)
    }
  }

  func tryInstallTap(on item: AVPlayerItem) {
    if !Thread.isMainThread {
      DispatchQueue.main.async { [weak self, weak item] in
        guard let self = self, let item = item else { return }
        self.tryInstallTap(on: item)
      }
      return
    }
    if khangIsHlsItem(item) {
      KhangIosDspCenter.shared.setHlsSkipped(true)
      return
    }
    KhangIosDspCenter.shared.setHlsSkipped(false)
    guard KhangIosDspCenter.shared.isAnyEffectActive() else { return }
    guard item.status == .readyToPlay else { return }
    guard item.audioMix == nil else { return }

    os_unfair_lock_lock(&lock)
    if attached || isLoadingTracks {
      os_unfair_lock_unlock(&lock)
      return
    }
    if let audioTrack = item.tracks
      .compactMap({ $0.assetTrack })
      .first(where: { $0.mediaType == .audio }) {
      attached = true
      os_unfair_lock_unlock(&lock)
      installTap(on: item, track: audioTrack)
      return
    }
    if #available(iOS 15.0, *) {
      isLoadingTracks = true
      os_unfair_lock_unlock(&lock)
      item.asset.loadTracks(withMediaType: .audio) { [weak self, weak item] tracks, _ in
        DispatchQueue.main.async {
          guard let self = self, let item = item else { return }
          os_unfair_lock_lock(&self.lock)
          self.isLoadingTracks = false
          if self.attached || item.audioMix != nil || khangIsHlsItem(item) {
            os_unfair_lock_unlock(&self.lock)
            return
          }
          guard let audioTrack = tracks?.first else {
            os_unfair_lock_unlock(&self.lock)
            return
          }
          self.attached = true
          os_unfair_lock_unlock(&self.lock)
          self.installTap(on: item, track: audioTrack)
        }
      }
    } else {
      guard let audioTrack = item.asset.tracks(withMediaType: .audio).first else {
        os_unfair_lock_unlock(&lock)
        return
      }
      attached = true
      os_unfair_lock_unlock(&lock)
      installTap(on: item, track: audioTrack)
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

    let applyMix = {
      guard !khangIsHlsItem(item), item.audioMix == nil else { return }
      if let player = KhangIosDspCenter.shared.currentPlayerSnapshot(),
         player.currentItem === item,
         player.rate > 0,
         KhangIosDspCenter.shared.isAnyEffectActive() {
        let savedRate = player.rate
        let now = player.currentTime()
        player.pause()
        item.audioMix = mix
        if now.isValid && !now.isIndefinite {
          player.seek(to: now, toleranceBefore: .zero, toleranceAfter: .zero) { finished in
            if finished {
              player.rate = savedRate
            }
          }
        } else {
          player.rate = savedRate
        }
      } else {
        item.audioMix = mix
      }
    }
    if Thread.isMainThread {
      applyMix()
    } else {
      DispatchQueue.main.async(execute: applyMix)
    }
  }
}

private final class KhangPlayerItemObserver: NSObject {
  private var currentItemObs: NSKeyValueObservation?

  init(player: AVPlayer) {
    super.init()
    currentItemObs = player.observe(\.currentItem, options: [.initial, .new]) { [weak player] _, change in
      guard let player = player else { return }
      let newItem = change.newValue ?? nil
      let isStandby = KhangIosDspCenter.shared.shouldTreatAsMutedStandby(player)
      if !isStandby {
        KhangIosDspCenter.shared.setCurrentItemIfActive(newItem, player: player)
      }
      khangAttachItemTapObserver(newItem, updateCurrentItem: !isStandby)
    }
  }
}

private func khangEnsurePlayerObserver(_ player: AVPlayer) {
  os_unfair_lock_lock(&khangAssocLock)
  let existing = objc_getAssociatedObject(player, &khangPlayerItemObsKey) as? KhangPlayerItemObserver
  os_unfair_lock_unlock(&khangAssocLock)
  if existing != nil { return }
  let obs = KhangPlayerItemObserver(player: player)
  os_unfair_lock_lock(&khangAssocLock)
  if objc_getAssociatedObject(player, &khangPlayerItemObsKey) == nil {
    objc_setAssociatedObject(
      player,
      &khangPlayerItemObsKey,
      obs,
      .OBJC_ASSOCIATION_RETAIN_NONATOMIC
    )
  }
  os_unfair_lock_unlock(&khangAssocLock)
}

private func khangAttachItemTapObserver(
  _ item: AVPlayerItem?,
  forceInstallNow: Bool = false,
  updateCurrentItem: Bool = true
) {
  guard let item = item else { return }
  if updateCurrentItem {
    KhangIosDspCenter.shared.setCurrentItem(item)
  }
  os_unfair_lock_lock(&khangAssocLock)
  var installer = objc_getAssociatedObject(item, &khangPlayerObserverKey) as? KhangItemTapInstaller
  os_unfair_lock_unlock(&khangAssocLock)
  if installer == nil {
    let created = KhangItemTapInstaller(item: item)
    os_unfair_lock_lock(&khangAssocLock)
    if let raced = objc_getAssociatedObject(item, &khangPlayerObserverKey) as? KhangItemTapInstaller {
      installer = raced
    } else {
      objc_setAssociatedObject(
        item,
        &khangPlayerObserverKey,
        created,
        .OBJC_ASSOCIATION_RETAIN_NONATOMIC
      )
      installer = created
    }
    os_unfair_lock_unlock(&khangAssocLock)
  }

  if forceInstallNow {
    installer?.tryInstallTap(on: item)
  }
}

extension AVPlayer {
  @objc dynamic func khang_replaceCurrentItem(with item: AVPlayerItem?) {
    khangEnsurePlayerObserver(self)
    let isMutedStandby = KhangIosDspCenter.shared.shouldTreatAsMutedStandby(self)
    if isMutedStandby {
      KhangIosDspCenter.shared.setStandbyPlayer(self, item: item)
      khangAttachItemTapObserver(item, updateCurrentItem: false)
    } else {
      KhangIosDspCenter.shared.setActivePlayer(self, item: item)
      khangAttachItemTapObserver(item, updateCurrentItem: true)
    }
    khang_replaceCurrentItem(with: item)
  }

  @objc dynamic func khang_play() {
    khangEnsurePlayerObserver(self)
    let isMutedStandby = KhangIosDspCenter.shared.shouldTreatAsMutedStandby(self)
    if isMutedStandby {
      KhangIosDspCenter.shared.setStandbyPlayer(self, item: self.currentItem)
      khangAttachItemTapObserver(self.currentItem, updateCurrentItem: false)
    } else {
      KhangIosDspCenter.shared.setActivePlayer(self, item: self.currentItem)
      khangAttachItemTapObserver(self.currentItem, updateCurrentItem: true)
    }
    khang_play()
  }

  @objc dynamic func khang_setRate(_ rate: Float) {
    khangEnsurePlayerObserver(self)
    if rate > 0.0 && self.volume > 0.0 {
      KhangIosDspCenter.shared.setActivePlayer(self, item: self.currentItem)
      khangAttachItemTapObserver(
        self.currentItem,
        forceInstallNow: KhangIosDspCenter.shared.isAnyEffectActive(),
        updateCurrentItem: true
      )
    } else if rate > 0.0 {
      khangAttachItemTapObserver(self.currentItem, updateCurrentItem: false)
    }
    khang_setRate(rate)
  }
}

extension AVQueuePlayer {
  @objc dynamic func khang_insertItem(_ item: AVPlayerItem, after afterItem: AVPlayerItem?) {
    khangEnsurePlayerObserver(self)
    let isMutedStandby = KhangIosDspCenter.shared.shouldTreatAsMutedStandby(self)
    if isMutedStandby {
      KhangIosDspCenter.shared.setStandbyPlayer(self, item: item)
      khangAttachItemTapObserver(item, updateCurrentItem: false)
    } else {
      KhangIosDspCenter.shared.setActivePlayer(self, item: item)
      khangAttachItemTapObserver(item, updateCurrentItem: true)
    }
    khang_insertItem(item, after: afterItem)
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

  if let origRate = class_getInstanceMethod(AVPlayer.self, #selector(setter: AVPlayer.rate)),
     let swizzledRate = class_getInstanceMethod(AVPlayer.self, #selector(AVPlayer.khang_setRate(_:))) {
    method_exchangeImplementations(origRate, swizzledRate)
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
  private var bgTaskLock = os_unfair_lock_s()
  private var bgTaskRefCount: Int = 0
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
    os_unfair_lock_lock(&bgTaskLock)
    bgTaskRefCount += 1
    let shouldStart = bgTaskId == .invalid
    os_unfair_lock_unlock(&bgTaskLock)
    guard shouldStart else { return }

    let newId = UIApplication.shared.beginBackgroundTask(withName: "KhangMusicTrackTransition") { [weak self] in
      self?.forceEndBgTransitionTask()
    }
    os_unfair_lock_lock(&bgTaskLock)
    if bgTaskRefCount > 0 && bgTaskId == .invalid {
      bgTaskId = newId
      os_unfair_lock_unlock(&bgTaskLock)
    } else {
      os_unfair_lock_unlock(&bgTaskLock)
      if newId != .invalid {
        UIApplication.shared.endBackgroundTask(newId)
      }
    }
  }

  private func endBgTransitionTask() {
    os_unfair_lock_lock(&bgTaskLock)
    if bgTaskRefCount > 0 {
      bgTaskRefCount -= 1
    }
    if bgTaskRefCount > 0 {
      os_unfair_lock_unlock(&bgTaskLock)
      return
    }
    let idToEnd = bgTaskId
    bgTaskId = .invalid
    os_unfair_lock_unlock(&bgTaskLock)
    if idToEnd != .invalid {
      UIApplication.shared.endBackgroundTask(idToEnd)
    }
  }

  private func forceEndBgTransitionTask() {
    os_unfair_lock_lock(&bgTaskLock)
    bgTaskRefCount = 0
    let idToEnd = bgTaskId
    bgTaskId = .invalid
    os_unfair_lock_unlock(&bgTaskLock)
    if idToEnd != .invalid {
      UIApplication.shared.endBackgroundTask(idToEnd)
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

  /// Retains all embedded Rust C-FFI symbols so Xcode dead-code stripping
  /// cannot drop functions resolved dynamically via `DynamicLibrary.process()`.
  @objc public static func keepRustCoreSymbols() -> Int {
    var acc = 0
    acc ^= Int(bitPattern: unsafeBitCast(khang_core_start as @convention(c) (UnsafePointer<CChar>?, UnsafePointer<CChar>?) -> UInt16, to: UnsafeRawPointer.self))
    acc ^= Int(bitPattern: unsafeBitCast(khang_core_port as @convention(c) () -> UInt16, to: UnsafeRawPointer.self))
    acc ^= Int(bitPattern: unsafeBitCast(khang_core_token as @convention(c) (UnsafeMutablePointer<CChar>?, Int) -> Int, to: UnsafeRawPointer.self))
    acc ^= Int(bitPattern: unsafeBitCast(khang_core_stop as @convention(c) () -> Void, to: UnsafeRawPointer.self))
    acc ^= Int(bitPattern: unsafeBitCast(khang_core_ensure_alive as @convention(c) () -> UInt16, to: UnsafeRawPointer.self))
    return acc
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    _ = Self.keepRustCoreSymbols()
    _ = khang_core_port()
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
          result(status)
        case "release", "releaseAll":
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
