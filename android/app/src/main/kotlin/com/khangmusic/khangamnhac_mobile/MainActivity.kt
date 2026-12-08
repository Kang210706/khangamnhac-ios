package com.khangmusic.khangamnhac_mobile

import android.media.audiofx.BassBoost
import android.media.audiofx.Equalizer
import android.media.audiofx.LoudnessEnhancer
import android.media.audiofx.PresetReverb
import android.media.audiofx.Virtualizer
import android.util.Log
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import kotlin.math.abs
import kotlin.math.ln
import kotlin.math.roundToInt

class MainActivity : AudioServiceActivity() {
    companion object {
        private const val TAG = "KhangDSP"
        private const val DSP_CHANNEL = "khang_music/dsp"
    }

    private data class SessionEffects(
        var equalizer: Equalizer? = null,
        var bassBoost: BassBoost? = null,
        var virtualizer: Virtualizer? = null,
        var presetReverb: PresetReverb? = null,
        var loudnessEnhancer: LoudnessEnhancer? = null
    )

    private val sessionMap = mutableMapOf<Int, SessionEffects>()

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, DSP_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "applyDsp" -> {
                        val sessionId = call.argument<Int>("sessionId") ?: 0
                        if (sessionId <= 0) {
                            result.success(false)
                            return@setMethodCallHandler
                        }
                        val eqEnabled = call.argument<Boolean>("eqEnabled") ?: false
                        val eqBands = call.argument<List<Number>>("eqBands")
                            ?.map { it.toDouble() }
                            ?: List(10) { 0.0 }
                        val reverbEnabled = call.argument<Boolean>("reverbEnabled") ?: false
                        val reverbMode = call.argument<String>("reverbMode") ?: "room"
                        val bassBoost = call.argument<Int>("bassBoost") ?: 0
                        val audio8DEnabled = call.argument<Boolean>("audio8DEnabled") ?: false
                        val loudnessGainMb = call.argument<Int>("loudnessGainMb") ?: 0

                        applyDspToSession(
                            sessionId = sessionId,
                            eqEnabled = eqEnabled,
                            eqBandsDb = eqBands,
                            reverbEnabled = reverbEnabled,
                            reverbMode = reverbMode,
                            bassBoostStrength = bassBoost,
                            audio8DEnabled = audio8DEnabled,
                            loudnessGainMb = loudnessGainMb
                        )
                        result.success(true)
                    }
                    "release" -> {
                        releaseAllEffects()
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun applyDspToSession(
        sessionId: Int,
        eqEnabled: Boolean,
        eqBandsDb: List<Double>,
        reverbEnabled: Boolean,
        reverbMode: String,
        bassBoostStrength: Int,
        audio8DEnabled: Boolean,
        loudnessGainMb: Int
    ) {
        val fx = sessionMap.getOrPut(sessionId) { SessionEffects() }

        // 1. Equalizer (map 10 desktop bands [32..16k Hz] onto hardware bands)
        try {
            if (fx.equalizer == null) {
                fx.equalizer = Equalizer(0, sessionId)
            }
            val eq = fx.equalizer
            if (eq != null) {
                val numBands = eq.numberOfBands.toInt()
                val range = eq.bandLevelRange
                val minMb = range[0].toInt()
                val maxMb = range[1].toInt()
                val desktopFreqs = doubleArrayOf(
                    32.0, 64.0, 125.0, 250.0, 500.0,
                    1000.0, 2000.0, 4000.0, 8000.0, 16000.0
                )
                for (b in 0 until numBands) {
                    val centerHz = (eq.getCenterFreq(b.toShort()) / 1000.0).coerceAtLeast(20.0)
                    val logCenter = ln(centerHz)
                    var bestIdx = 0
                    var bestDist = Double.MAX_VALUE
                    for (i in desktopFreqs.indices) {
                        val dist = abs(ln(desktopFreqs[i]) - logCenter)
                        if (dist < bestDist) {
                            bestDist = dist
                            bestIdx = i
                        }
                    }
                    val db = eqBandsDb.getOrElse(bestIdx) { 0.0 }.coerceIn(-12.0, 12.0)
                    val targetMb = (db * 100.0).roundToInt().coerceIn(minMb, maxMb)
                    eq.setBandLevel(b.toShort(), targetMb.toShort())
                }
                eq.enabled = eqEnabled
            }
        } catch (e: Throwable) {
            Log.w(TAG, "Equalizer failed on session=$sessionId: ${e.message}")
        }

        // 2. BassBoost (0..1000)
        try {
            if (fx.bassBoost == null && bassBoostStrength > 0) {
                fx.bassBoost = BassBoost(0, sessionId)
            }
            fx.bassBoost?.let { bb ->
                val clamped = bassBoostStrength.coerceIn(0, 1000)
                if (bb.strengthSupported) {
                    bb.setStrength(clamped.toShort())
                }
                bb.enabled = clamped > 0
            }
        } catch (e: Throwable) {
            Log.w(TAG, "BassBoost failed on session=$sessionId: ${e.message}")
        }

        // 3. PresetReverb (room / hall / plate)
        try {
            if (fx.presetReverb == null && reverbEnabled) {
                fx.presetReverb = PresetReverb(0, sessionId)
            }
            fx.presetReverb?.let { rev ->
                rev.preset = when (reverbMode) {
                    "hall" -> PresetReverb.PRESET_LARGEHALL
                    "plate" -> PresetReverb.PRESET_PLATE
                    else -> PresetReverb.PRESET_MEDIUMROOM
                }
                rev.enabled = reverbEnabled
            }
        } catch (e: Throwable) {
            Log.w(TAG, "PresetReverb failed on session=$sessionId: ${e.message}")
        }

        // 4. Virtualizer (8D / Spatial Audio)
        try {
            if (fx.virtualizer == null && audio8DEnabled) {
                fx.virtualizer = Virtualizer(0, sessionId)
            }
            fx.virtualizer?.let { virt ->
                if (virt.strengthSupported) {
                    virt.setStrength(if (audio8DEnabled) 950.toShort() else 0.toShort())
                }
                virt.enabled = audio8DEnabled
            }
        } catch (e: Throwable) {
            Log.w(TAG, "Virtualizer failed on session=$sessionId: ${e.message}")
        }

        // 5. LoudnessEnhancer (0..600 mB)
        try {
            if (fx.loudnessEnhancer == null && loudnessGainMb > 0) {
                fx.loudnessEnhancer = LoudnessEnhancer(sessionId)
            }
            fx.loudnessEnhancer?.let { le ->
                le.setTargetGain(loudnessGainMb.coerceIn(0, 1200))
                le.enabled = loudnessGainMb > 0
            }
        } catch (e: Throwable) {
            Log.w(TAG, "LoudnessEnhancer failed on session=$sessionId: ${e.message}")
        }

        Log.d(
            TAG,
            "Applied DSP session=$sessionId eq=$eqEnabled rev=$reverbEnabled($reverbMode) bass=$bassBoostStrength 8d=$audio8DEnabled loud=$loudnessGainMb"
        )
    }

    private fun releaseAllEffects() {
        for ((_, fx) in sessionMap) {
            try { fx.equalizer?.release() } catch (_: Throwable) {}
            try { fx.bassBoost?.release() } catch (_: Throwable) {}
            try { fx.virtualizer?.release() } catch (_: Throwable) {}
            try { fx.presetReverb?.release() } catch (_: Throwable) {}
            try { fx.loudnessEnhancer?.release() } catch (_: Throwable) {}
        }
        sessionMap.clear()
    }

    override fun onDestroy() {
        releaseAllEffects()
        super.onDestroy()
    }
}
