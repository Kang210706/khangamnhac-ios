package com.khangmusic.khangamnhac_mobile

import android.content.ClipData
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.media.MediaScannerConnection
import android.media.audiofx.BassBoost
import android.media.audiofx.DynamicsProcessing
import android.media.audiofx.EnvironmentalReverb
import android.media.audiofx.Equalizer
import android.media.audiofx.LoudnessEnhancer
import android.media.audiofx.PresetReverb
import android.media.audiofx.Virtualizer
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.provider.MediaStore
import android.provider.Settings
import android.util.Log
import androidx.core.content.FileProvider
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.lang.ref.WeakReference
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.ln
import kotlin.math.log10
import kotlin.math.roundToInt
import kotlin.math.sin

private object KhangAndroidDspCenter {
    private const val TAG = "KhangDSP"
    private val DP_CUTOFFS_HZ = floatArrayOf(
        45f, 90f, 180f, 355f, 710f, 1400f, 2800f, 5600f, 11200f, 20000f
    )
    private val DESKTOP_FREQS_HZ = doubleArrayOf(
        32.0, 64.0, 125.0, 250.0, 500.0,
        1000.0, 2000.0, 4000.0, 8000.0, 16000.0
    )

    private data class SessionEffects(
        var dynamicsProcessing: DynamicsProcessing? = null,
        var equalizer: Equalizer? = null,
        var bassBoost: BassBoost? = null,
        var virtualizer: Virtualizer? = null,
        var loudnessEnhancer: LoudnessEnhancer? = null,
        var baseGainDb: Float = 0f,
        var audio8DEnabled: Boolean = false,
        var lastTouchedMs: Long = 0L
    )

    private val sessionMap = mutableMapOf<Int, SessionEffects>()
    private var auxEnvReverb: EnvironmentalReverb? = null
    private var auxPresetReverb: PresetReverb? = null
    private val mainHandler = Handler(Looper.getMainLooper())
    private var audio8DLfoRunnable: Runnable? = null
    private var audio8DLfoActive = false
    private var justAudioPluginRef: WeakReference<Any>? = null

    fun bindEngine(flutterEngine: FlutterEngine) {
        try {
            @Suppress("UNCHECKED_CAST")
            val pluginClass = Class.forName("com.ryanheise.just_audio.JustAudioPlugin")
                as Class<out FlutterPlugin>
            val plugin = flutterEngine.plugins.get(pluginClass)
            if (plugin != null) {
                justAudioPluginRef = WeakReference(plugin)
            }
        } catch (t: Throwable) {
            Log.w(TAG, "Unable to bind JustAudioPlugin: ${t.message}")
        }
    }

    private fun <T> runOnMainSync(action: () -> T): T? {
        if (Looper.myLooper() == Looper.getMainLooper()) {
            return action()
        }
        var result: T? = null
        val latch = CountDownLatch(1)
        mainHandler.post {
            try {
                result = action()
            } finally {
                latch.countDown()
            }
        }
        try {
            latch.await(500L, TimeUnit.MILLISECONDS)
        } catch (_: InterruptedException) {}
        return result
    }

    private fun getActiveExoPlayersOnMain(): List<Any> {
        val plugin = justAudioPluginRef?.get() ?: return emptyList()
        return try {
            val handlerField = plugin.javaClass.getDeclaredField("methodCallHandler")
            handlerField.isAccessible = true
            val handler = handlerField.get(plugin) ?: return emptyList()

            val playersField = handler.javaClass.getDeclaredField("players")
            playersField.isAccessible = true
            val playersMap = playersField.get(handler) as? Map<*, *> ?: return emptyList()

            val exoPlayers = mutableListOf<Any>()
            for (audioPlayer in playersMap.values) {
                if (audioPlayer == null) continue
                try {
                    val playerField = audioPlayer.javaClass.getDeclaredField("player")
                    playerField.isAccessible = true
                    val exo = playerField.get(audioPlayer)
                    if (exo != null) {
                        exoPlayers.add(exo)
                    }
                } catch (_: Throwable) {}
            }
            exoPlayers
        } catch (t: Throwable) {
            Log.w(TAG, "Inspecting JustAudioPlugin players failed: ${t.message}")
            emptyList()
        }
    }

    private fun disableJustAudioOffload(): Boolean {
        return runOnMainSync {
            val exoPlayers = getActiveExoPlayersOnMain()
            if (exoPlayers.isEmpty()) return@runOnMainSync false
            var updated = 0
            try {
                val offloadBuilderClass = Class.forName(
                    "androidx.media3.common.TrackSelectionParameters\$AudioOffloadPreferences\$Builder"
                )
                val offloadClass = Class.forName(
                    "androidx.media3.common.TrackSelectionParameters\$AudioOffloadPreferences"
                )
                val trackSelClass = Class.forName("androidx.media3.common.TrackSelectionParameters")

                for (exo in exoPlayers) {
                    try {
                        val currentParams = exo.javaClass.getMethod("getTrackSelectionParameters").invoke(exo) ?: continue
                        val paramsBuilder = currentParams.javaClass.getMethod("buildUpon").invoke(currentParams) ?: continue
                        val offloadBuilder = offloadBuilderClass.getDeclaredConstructor().newInstance()
                        offloadBuilderClass
                            .getMethod("setAudioOffloadMode", Int::class.javaPrimitiveType)
                            .invoke(offloadBuilder, 0) // AUDIO_OFFLOAD_MODE_DISABLED
                        val offloadPrefs = offloadBuilderClass.getMethod("build").invoke(offloadBuilder)
                        paramsBuilder.javaClass
                            .getMethod("setAudioOffloadPreferences", offloadClass)
                            .invoke(paramsBuilder, offloadPrefs)
                        val newParams = paramsBuilder.javaClass.getMethod("build").invoke(paramsBuilder)
                        exo.javaClass
                            .getMethod("setTrackSelectionParameters", trackSelClass)
                            .invoke(exo, newParams)
                        updated++
                    } catch (t: Throwable) {
                        Log.w(TAG, "Failed to disable offload on ExoPlayer: ${t.message}")
                    }
                }
            } catch (t: Throwable) {
                Log.w(TAG, "AudioOffloadPreferences reflection failed: ${t.message}")
            }
            updated > 0
        } ?: false
    }

    private fun applyAuxEffectToAllPlayers(effectId: Int, sendLevel: Float) {
        runOnMainSync {
            val exoPlayers = getActiveExoPlayersOnMain()
            if (exoPlayers.isEmpty()) return@runOnMainSync
            try {
                val auxClass = Class.forName("androidx.media3.common.AuxEffectInfo")
                val auxInfo = auxClass
                    .getConstructor(Int::class.javaPrimitiveType, Float::class.javaPrimitiveType)
                    .newInstance(effectId, sendLevel)
                for (exo in exoPlayers) {
                    try {
                        exo.javaClass.getMethod("setAuxEffectInfo", auxClass).invoke(exo, auxInfo)
                    } catch (t: Throwable) {
                        Log.w(TAG, "setAuxEffectInfo failed: ${t.message}")
                    }
                }
            } catch (t: Throwable) {
                Log.w(TAG, "AuxEffectInfo reflection failed: ${t.message}")
            }
        }
    }

    fun applyDspToSession(
        sessionId: Int,
        eqEnabled: Boolean,
        eqBandsDb: List<Double>,
        reverbEnabled: Boolean,
        reverbMode: String,
        bassBoostStrength: Int,
        audio8DEnabled: Boolean,
        loudnessGainMb: Int
    ): Map<String, Any?> {
        val fx = sessionMap.getOrPut(sessionId) { SessionEffects() }
        fx.lastTouchedMs = SystemClock.elapsedRealtime()
        if (sessionMap.size > 2) {
            pruneOldSessions(keepSessionId = sessionId)
        }

        val errors = mutableListOf<String>()
        val anyEffectActive = eqEnabled || reverbEnabled || bassBoostStrength > 0 ||
            audio8DEnabled || loudnessGainMb > 0
        val offloadDisabled = if (anyEffectActive) disableJustAudioOffload() else false

        var dpActive = false
        var eqActive = false
        var reverbActive = false
        var appliedReverbLevel = -9000
        var appliedDecayTime = 0
        var bassActive = false
        var virtualizerActive = false
        var loudnessActive = false

        // 1. 10-band DynamicsProcessing PreEq + Bass Shelf + Limiter + 8D Panning Host (API 28+), zero postEq coloration
        val preEqActive = eqEnabled || bassBoostStrength > 0
        val needDp = Build.VERSION.SDK_INT >= Build.VERSION_CODES.P &&
            (preEqActive || audio8DEnabled || loudnessGainMb > 0)
        var preEqReadback = false
        var postEqReadback = false
        var band0Db = 0f
        val baseGainDb = (loudnessGainMb / 100.0f).coerceIn(0f, 12f)

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            try {
                if (fx.dynamicsProcessing == null && needDp) {
                    val config = DynamicsProcessing.Config.Builder(
                        DynamicsProcessing.VARIANT_FAVOR_FREQUENCY_RESOLUTION,
                        2,
                        true,
                        10,
                        false,
                        0,
                        true,
                        10,
                        true
                    ).build()
                    fx.dynamicsProcessing = DynamicsProcessing(100, sessionId, config)
                }
                fx.dynamicsProcessing?.let { dp ->
                    if (!audio8DEnabled) {
                        dp.setInputGainAllChannelsTo(if (needDp) baseGainDb else 0f)
                    }

                    val preEq = DynamicsProcessing.Eq(true, preEqActive, 10)
                    val bassNorm = (bassBoostStrength.coerceIn(0, 1000) / 1000.0f)
                    for (b in 0 until 10) {
                        val eqDb = if (eqEnabled) {
                            eqBandsDb.getOrElse(b) { 0.0 }.toFloat().coerceIn(-12f, 12f)
                        } else {
                            0f
                        }
                        val bassShelfDb = when (b) {
                            0 -> 10.0f * bassNorm
                            1 -> 7.5f * bassNorm
                            2 -> 4.0f * bassNorm
                            else -> 0f
                        }
                        val totalDb = (eqDb + bassShelfDb).coerceIn(-15f, 15f)
                        val band = preEq.getBand(b)
                        band.isEnabled = preEqActive
                        band.cutoffFrequency = DP_CUTOFFS_HZ[b]
                        band.gain = totalDb
                    }
                    dp.setPreEqAllChannelsTo(preEq)

                    // Explicitly disable postEq so there is zero unrequested contour/coloration
                    val postEq = DynamicsProcessing.Eq(true, false, 10)
                    for (b in 0 until 10) {
                        val pBand = postEq.getBand(b)
                        pBand.isEnabled = false
                        pBand.cutoffFrequency = DP_CUTOFFS_HZ[b]
                        pBand.gain = 0f
                    }
                    dp.setPostEqAllChannelsTo(postEq)

                    val limiter = DynamicsProcessing.Limiter(
                        true,
                        true,
                        0,
                        1.0f,
                        50.0f,
                        4.0f,
                        -1.0f,
                        0.0f
                    )
                    dp.setLimiterAllChannelsTo(limiter)
                    dp.enabled = needDp
                    dpActive = dp.enabled
                    try {
                        val readEq = dp.getPreEqByChannelIndex(0)
                        preEqReadback = readEq.isEnabled
                        band0Db = readEq.getBand(0).gain
                        postEqReadback = dp.getPostEqByChannelIndex(0).isEnabled
                    } catch (_: Throwable) {}
                }
            } catch (e: Throwable) {
                errors.add("DP:${e.message}")
                Log.w(TAG, "DynamicsProcessing failed on session=$sessionId: ${e.message}")
            }
        }

        // 2. Legacy Equalizer / BassBoost / LoudnessEnhancer ONLY when !dpActive (avoid double-applying gain/bass)
        val hwEqActive = !dpActive && (eqEnabled || bassBoostStrength > 0)
        try {
            if (fx.equalizer == null && hwEqActive) {
                fx.equalizer = Equalizer(100, sessionId)
            }
            fx.equalizer?.let { eq ->
                if (hwEqActive) {
                    val numBands = eq.numberOfBands.toInt()
                    val range = eq.bandLevelRange
                    val minMb = range[0].toInt()
                    val maxMb = range[1].toInt()
                    val bassNormEq = bassBoostStrength.coerceIn(0, 1000) / 1000.0
                    for (b in 0 until numBands) {
                        val centerHz = (eq.getCenterFreq(b.toShort()) / 1000.0).coerceAtLeast(20.0)
                        val logCenter = ln(centerHz)
                        var bestIdx = 0
                        var bestDist = Double.MAX_VALUE
                        for (i in DESKTOP_FREQS_HZ.indices) {
                            val dist = abs(ln(DESKTOP_FREQS_HZ[i]) - logCenter)
                            if (dist < bestDist) {
                                bestDist = dist
                                bestIdx = i
                            }
                        }
                        var db = if (eqEnabled) eqBandsDb.getOrElse(bestIdx) { 0.0 }.coerceIn(-12.0, 12.0) else 0.0
                        if (bassBoostStrength > 0 && centerHz <= 200.0) {
                            db += (if (centerHz <= 90.0) 9.0 else 5.0) * bassNormEq
                        }
                        val targetMb = (db.coerceIn(-15.0, 15.0) * 100.0).roundToInt().coerceIn(minMb, maxMb)
                        eq.setBandLevel(b.toShort(), targetMb.toShort())
                    }
                }
                eq.enabled = hwEqActive
                eqActive = eq.enabled
            }
        } catch (e: Throwable) {
            errors.add("EQ:${e.message}")
            Log.w(TAG, "Equalizer failed on session=$sessionId: ${e.message}")
        }

        val hwBassActive = !dpActive && bassBoostStrength > 0
        try {
            if (fx.bassBoost == null && hwBassActive) {
                fx.bassBoost = BassBoost(100, sessionId)
            }
            fx.bassBoost?.let { bb ->
                val clamped = bassBoostStrength.coerceIn(0, 1000)
                if (hwBassActive && bb.strengthSupported) {
                    bb.setStrength(clamped.toShort())
                }
                bb.enabled = hwBassActive
                bassActive = bb.enabled
            }
        } catch (e: Throwable) {
            errors.add("Bass:${e.message}")
            Log.w(TAG, "BassBoost failed on session=$sessionId: ${e.message}")
        }

        val hwLoudnessActive = !dpActive && loudnessGainMb > 0
        try {
            if (fx.loudnessEnhancer == null && hwLoudnessActive) {
                fx.loudnessEnhancer = LoudnessEnhancer(sessionId)
            }
            fx.loudnessEnhancer?.let { le ->
                if (hwLoudnessActive) {
                    le.setTargetGain(loudnessGainMb.coerceIn(0, 1200))
                }
                le.enabled = hwLoudnessActive
                loudnessActive = le.enabled
            }
        } catch (e: Throwable) {
            errors.add("Loud:${e.message}")
            Log.w(TAG, "LoudnessEnhancer failed on session=$sessionId: ${e.message}")
        }

        // 3. True Auxiliary Reverb on session 0 (outside sessionMap) + AuxEffectInfo send on all active ExoPlayers
        var auxEffectId = 0
        val sendLevel = when (reverbMode) {
            "hall" -> 0.58f
            "plate" -> 0.45f
            else -> 0.32f
        }
        try {
            if (reverbEnabled) {
                if (auxEnvReverb == null) {
                    auxEnvReverb = EnvironmentalReverb(100, 0)
                }
                auxEnvReverb?.let { rev ->
                    rev.roomLevel = (-400).toShort()
                    when (reverbMode) {
                        "hall" -> {
                            rev.roomHFLevel = (-100).toShort()
                            rev.decayTime = 3600
                            rev.decayHFRatio = 850.toShort()
                            rev.reflectionsLevel = (-200).toShort()
                            rev.reflectionsDelay = 40
                            rev.reverbLevel = 700.toShort()
                            rev.reverbDelay = 55
                            rev.diffusion = 1000.toShort()
                            rev.density = 1000.toShort()
                            appliedReverbLevel = 700
                            appliedDecayTime = 3600
                        }
                        "plate" -> {
                            rev.roomHFLevel = 0.toShort()
                            rev.decayTime = 2400
                            rev.decayHFRatio = 950.toShort()
                            rev.reflectionsLevel = (-300).toShort()
                            rev.reflectionsDelay = 14
                            rev.reverbLevel = 450.toShort()
                            rev.reverbDelay = 22
                            rev.diffusion = 1000.toShort()
                            rev.density = 1000.toShort()
                            appliedReverbLevel = 450
                            appliedDecayTime = 2400
                        }
                        else -> {
                            rev.roomHFLevel = (-250).toShort()
                            rev.decayTime = 1400
                            rev.decayHFRatio = 750.toShort()
                            rev.reflectionsLevel = (-400).toShort()
                            rev.reflectionsDelay = 20
                            rev.reverbLevel = 150.toShort()
                            rev.reverbDelay = 30
                            rev.diffusion = 900.toShort()
                            rev.density = 900.toShort()
                            appliedReverbLevel = 150
                            appliedDecayTime = 1400
                        }
                    }
                    rev.enabled = true
                    if (rev.enabled) {
                        reverbActive = true
                        auxEffectId = rev.id
                    }
                }
            } else {
                auxEnvReverb?.let { rev ->
                    rev.roomLevel = (-9000).toShort()
                    rev.reverbLevel = (-9000).toShort()
                    rev.enabled = false
                }
            }
        } catch (e: Throwable) {
            errors.add("Rev:${e.message}")
            Log.w(TAG, "Session-0 EnvironmentalReverb failed: ${e.message}")
        }

        if (reverbEnabled && !reverbActive) {
            try {
                if (auxPresetReverb == null) {
                    auxPresetReverb = PresetReverb(100, 0)
                }
                auxPresetReverb?.let { pr ->
                    pr.preset = when (reverbMode) {
                        "hall" -> PresetReverb.PRESET_LARGEHALL
                        "plate" -> PresetReverb.PRESET_PLATE
                        else -> PresetReverb.PRESET_MEDIUMROOM
                    }
                    pr.enabled = true
                    if (pr.enabled) {
                        reverbActive = true
                        auxEffectId = pr.id
                    }
                }
            } catch (e: Throwable) {
                errors.add("PresetRev:${e.message}")
            }
        } else if (!reverbEnabled) {
            try { auxPresetReverb?.enabled = false } catch (_: Throwable) {}
        }

        if (reverbEnabled && reverbActive && auxEffectId > 0) {
            applyAuxEffectToAllPlayers(auxEffectId, sendLevel)
        } else {
            applyAuxEffectToAllPlayers(0, 0f)
        }

        // 4. 8D Spatial Panning via DynamicsProcessing (fallback to Virtualizer only when !dpActive)
        val useLegacyVirtualizer = !dpActive && audio8DEnabled
        try {
            if (fx.virtualizer == null && useLegacyVirtualizer) {
                fx.virtualizer = Virtualizer(100, sessionId)
            }
            fx.virtualizer?.let { virt ->
                if (useLegacyVirtualizer && virt.strengthSupported) {
                    virt.setStrength(1000.toShort())
                }
                virt.enabled = useLegacyVirtualizer
                virtualizerActive = virt.enabled
            }
        } catch (e: Throwable) {
            errors.add("Virt:${e.message}")
            Log.w(TAG, "Virtualizer failed on session=$sessionId: ${e.message}")
        }

        fx.baseGainDb = if (dpActive) baseGainDb else 0f
        fx.audio8DEnabled = audio8DEnabled && dpActive && fx.dynamicsProcessing != null
        if (fx.audio8DEnabled) {
            ensureAudio8DLfoRunning()
        } else {
            stopAudio8DLfoIfNoneActive()
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                try {
                    fx.dynamicsProcessing?.setInputGainAllChannelsTo(if (dpActive) baseGainDb else 0f)
                } catch (_: Throwable) {}
            }
        }

        Log.i(
            TAG,
            "sessionId=$sessionId offloadDisabled=$offloadDisabled dpActive=$dpActive preEqEnabled=$preEqReadback postEqEnabled=$postEqReadback band0Db=$band0Db eqActive=$eqActive reverbActive=$reverbActive($reverbMode level=$appliedReverbLevel decay=$appliedDecayTime auxId=$auxEffectId) bassActive=$bassActive($bassBoostStrength) virtualizerActive=$virtualizerActive audio8DLfoActive=$audio8DLfoActive loudnessActive=$loudnessActive($loudnessGainMb) errors=$errors"
        )

        return mapOf(
            "ok" to errors.isEmpty(),
            "sessionId" to sessionId,
            "offloadDisabled" to offloadDisabled,
            "dpActive" to dpActive,
            "preEqEnabled" to preEqReadback,
            "postEqEnabled" to postEqReadback,
            "band0Db" to band0Db,
            "eqActive" to (eqActive || (preEqReadback && eqEnabled)),
            "reverbActive" to reverbActive,
            "reverbLevel" to appliedReverbLevel,
            "decayTime" to appliedDecayTime,
            "bassActive" to (bassActive || (preEqReadback && bassBoostStrength > 0)),
            "virtualizerActive" to virtualizerActive,
            "audio8DLfoActive" to audio8DLfoActive,
            "loudnessActive" to (loudnessActive || (dpActive && loudnessGainMb > 0)),
            "errors" to errors
        )
    }

    private fun ensureAudio8DLfoRunning() {
        if (audio8DLfoActive && audio8DLfoRunnable != null) return
        audio8DLfoActive = true
        var loggedSample = false
        val runnable = object : Runnable {
            override fun run() {
                if (!audio8DLfoActive) return
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                    val activeSessions = sessionMap.values.filter {
                        it.audio8DEnabled && it.dynamicsProcessing?.enabled == true
                    }
                    if (activeSessions.isEmpty()) {
                        stopAudio8DLfo()
                        return
                    }
                    // Smooth 6.0-second 360-degree L/R equal-power panning orbit ([-16 dB, 0 dB])
                    val elapsedSec = SystemClock.elapsedRealtime() / 1000.0
                    val angle = (2.0 * PI * elapsedSec / 6.0) % (2.0 * PI)
                    val pan = sin(angle) // -1.0 .. +1.0
                    val theta = (pan + 1.0) * 0.25 * PI // 0 .. PI/2
                    val leftAttenDb = (20.0 * log10(cos(theta).coerceAtLeast(0.158489)))
                        .toFloat().coerceIn(-16.0f, 0.0f)
                    val rightAttenDb = (20.0 * log10(sin(theta).coerceAtLeast(0.158489)))
                        .toFloat().coerceIn(-16.0f, 0.0f)

                    for (s in activeSessions) {
                        val dp = s.dynamicsProcessing ?: continue
                        try {
                            if (dp.channelCount >= 2) {
                                val leftGain = s.baseGainDb + leftAttenDb
                                val rightGain = s.baseGainDb + rightAttenDb
                                dp.setInputGainbyChannel(0, leftGain)
                                dp.setInputGainbyChannel(1, rightGain)
                                if (!loggedSample) {
                                    loggedSample = true
                                    Log.i(TAG, "8D LFO active ch0Gain=$leftGain ch1Gain=$rightGain")
                                }
                            } else {
                                dp.setInputGainAllChannelsTo(s.baseGainDb)
                            }
                        } catch (_: Throwable) {}
                    }
                }
                mainHandler.postDelayed(this, 50L)
            }
        }
        audio8DLfoRunnable = runnable
        mainHandler.post(runnable)
    }

    private fun stopAudio8DLfoIfNoneActive() {
        val anyActive = sessionMap.values.any {
            it.audio8DEnabled &&
                Build.VERSION.SDK_INT >= Build.VERSION_CODES.P &&
                it.dynamicsProcessing?.enabled == true
        }
        if (!anyActive) {
            stopAudio8DLfo()
        }
    }

    private fun stopAudio8DLfo() {
        audio8DLfoActive = false
        audio8DLfoRunnable?.let { mainHandler.removeCallbacks(it) }
        audio8DLfoRunnable = null
    }

    private fun releaseSessionEffects(fx: SessionEffects) {
        try { fx.dynamicsProcessing?.release() } catch (_: Throwable) {}
        try { fx.equalizer?.release() } catch (_: Throwable) {}
        try { fx.bassBoost?.release() } catch (_: Throwable) {}
        try { fx.virtualizer?.release() } catch (_: Throwable) {}
        try { fx.loudnessEnhancer?.release() } catch (_: Throwable) {}
    }

    private fun pruneOldSessions(keepSessionId: Int) {
        while (sessionMap.size > 2) {
            val victim = sessionMap.entries
                .filter { it.key != keepSessionId }
                .minWithOrNull(
                    compareBy<Map.Entry<Int, SessionEffects>>(
                        { it.value.dynamicsProcessing?.enabled == true || it.value.audio8DEnabled },
                        { it.value.lastTouchedMs }
                    )
                ) ?: break
            sessionMap.remove(victim.key)?.let { releaseSessionEffects(it) }
        }
    }

    fun releaseAllEffects() {
        stopAudio8DLfo()
        applyAuxEffectToAllPlayers(0, 0f)
        for ((_, fx) in sessionMap) {
            releaseSessionEffects(fx)
        }
        sessionMap.clear()
        try { auxEnvReverb?.release() } catch (_: Throwable) {}
        auxEnvReverb = null
        try { auxPresetReverb?.release() } catch (_: Throwable) {}
        auxPresetReverb = null
    }
}

class MainActivity : AudioServiceActivity() {
    companion object {
        private const val TAG = "KhangDSP"
        private const val DSP_CHANNEL = "khang_music/dsp"
        private const val ROUTE_CHANNEL = "khang_music/audio_route"
        private const val PHOTO_SAVER_CHANNEL = "khang_music/photo_saver"
        private const val SHARE_CHANNEL = "khang_music/share"
    }

    private val mainHandler = Handler(Looper.getMainLooper())

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        KhangAndroidDspCenter.bindEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, DSP_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "applyDsp" -> {
                        val sessionId = call.argument<Int>("sessionId") ?: 0
                        if (sessionId <= 0) {
                            result.success(mapOf("ok" to false, "sessionId" to sessionId))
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

                        val status = KhangAndroidDspCenter.applyDspToSession(
                            sessionId = sessionId,
                            eqEnabled = eqEnabled,
                            eqBandsDb = eqBands,
                            reverbEnabled = reverbEnabled,
                            reverbMode = reverbMode,
                            bassBoostStrength = bassBoost,
                            audio8DEnabled = audio8DEnabled,
                            loudnessGainMb = loudnessGainMb
                        )
                        result.success(status)
                    }
                    "release", "releaseAll" -> {
                        KhangAndroidDspCenter.releaseAllEffects()
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, ROUTE_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getCurrentRoute" -> {
                        result.success(getCurrentAudioRouteInfo())
                    }
                    "selectOutputDevice" -> {
                        val deviceId = call.argument<Int>("deviceId") ?: -1
                        val ok = selectAudioOutputDevice(deviceId)
                        result.success(ok)
                    }
                    "openSystemOutputSwitcher" -> {
                        openSystemVolumeOrOutputPanel()
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, PHOTO_SAVER_CHANNEL)
            .setMethodCallHandler { call, result ->
                if (call.method != "saveImageBytes") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val bytes = call.arguments as? ByteArray
                if (bytes == null || bytes.isEmpty()) {
                    result.error("INVALID_IMAGE", "Invalid image data", null)
                    return@setMethodCallHandler
                }
                Thread {
                    try {
                        savePngToGallery(bytes)
                        mainHandler.post { result.success(true) }
                    } catch (t: Throwable) {
                        mainHandler.post {
                            result.error("SAVE_FAILED", t.message ?: "Failed to save image", null)
                        }
                    }
                }.start()
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, SHARE_CHANNEL)
            .setMethodCallHandler { call, result ->
                if (call.method != "shareImage") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val path = call.argument<String>("path")
                val text = call.argument<String>("text")
                if (path.isNullOrBlank()) {
                    result.error("INVALID_PATH", "Image path is missing", null)
                    return@setMethodCallHandler
                }
                val file = File(path)
                if (!file.exists() || file.length() <= 0L) {
                    result.error("FILE_NOT_FOUND", "Image file does not exist", null)
                    return@setMethodCallHandler
                }
                try {
                    val uri = FileProvider.getUriForFile(
                        this,
                        "${applicationContext.packageName}.fileprovider",
                        file
                    )
                    val sendIntent = Intent(Intent.ACTION_SEND).apply {
                        type = "image/png"
                        putExtra(Intent.EXTRA_STREAM, uri)
                        if (!text.isNullOrBlank()) {
                            putExtra(Intent.EXTRA_TEXT, text)
                        }
                        clipData = ClipData.newRawUri("Khang Music Lyrics", uri)
                        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    }
                    val chooser = Intent.createChooser(sendIntent, "Chia sẻ thẻ lyrics").apply {
                        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    }
                    startActivity(chooser)
                    result.success(true)
                } catch (t: Throwable) {
                    result.error("SHARE_FAILED", t.message ?: "Failed to share image", null)
                }
            }
    }

    private fun savePngToGallery(bytes: ByteArray) {
        val filename = "KhangMusic_${System.currentTimeMillis()}.png"
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val values = ContentValues().apply {
                put(MediaStore.Images.Media.DISPLAY_NAME, filename)
                put(MediaStore.Images.Media.MIME_TYPE, "image/png")
                put(
                    MediaStore.Images.Media.RELATIVE_PATH,
                    "${Environment.DIRECTORY_PICTURES}/KhangMusic"
                )
                put(MediaStore.Images.Media.IS_PENDING, 1)
            }
            val uri = contentResolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values)
                ?: throw IOException("MediaStore insert returned null")
            try {
                contentResolver.openOutputStream(uri)?.use { out ->
                    out.write(bytes)
                    out.flush()
                } ?: throw IOException("Unable to open MediaStore output stream")
                values.clear()
                values.put(MediaStore.Images.Media.IS_PENDING, 0)
                contentResolver.update(uri, values, null, null)
            } catch (t: Throwable) {
                try {
                    contentResolver.delete(uri, null, null)
                } catch (_: Throwable) {}
                throw t
            }
        } else {
            @Suppress("DEPRECATION")
            val picturesDir = Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_PICTURES)
            val khangDir = File(picturesDir, "KhangMusic")
            if (!khangDir.exists() && !khangDir.mkdirs()) {
                throw IOException("Cannot create Pictures/KhangMusic directory")
            }
            val outFile = File(khangDir, filename)
            FileOutputStream(outFile).use { out ->
                out.write(bytes)
                out.flush()
            }
            MediaScannerConnection.scanFile(
                applicationContext,
                arrayOf(outFile.absolutePath),
                arrayOf("image/png"),
                null
            )
        }
    }

    private fun getCurrentAudioRouteInfo(): Map<String, Any?> {
        val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
        val outputs = am.getDevices(AudioManager.GET_DEVICES_OUTPUTS)
        val deviceList = mutableListOf<Map<String, Any?>>()

        var activeName = "Loa điện thoại"
        var activePort = "builtInSpeaker"
        var isExternal = false
        var activeId = -1

        val currentCommId = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            am.communicationDevice?.id ?: -1
        } else {
            -1
        }

        for (d in outputs) {
            val type = d.type
            val (label, portType, external) = when (type) {
                AudioDeviceInfo.TYPE_BLUETOOTH_A2DP -> Triple(
                    d.productName?.toString()?.takeIf { it.isNotBlank() } ?: "Bluetooth Audio",
                    "bluetooth",
                    true
                )
                AudioDeviceInfo.TYPE_BLE_HEADSET,
                AudioDeviceInfo.TYPE_BLE_SPEAKER -> Triple(
                    d.productName?.toString()?.takeIf { it.isNotBlank() } ?: "Bluetooth LE Audio",
                    "bluetooth",
                    true
                )
                AudioDeviceInfo.TYPE_BLUETOOTH_SCO -> Triple(
                    d.productName?.toString()?.takeIf { it.isNotBlank() } ?: "Bluetooth Headset",
                    "bluetooth",
                    true
                )
                AudioDeviceInfo.TYPE_WIRED_HEADSET,
                AudioDeviceInfo.TYPE_WIRED_HEADPHONES -> Triple(
                    d.productName?.toString()?.takeIf { it.isNotBlank() } ?: "Tai nghe có dây",
                    "headphone",
                    true
                )
                AudioDeviceInfo.TYPE_USB_HEADSET,
                AudioDeviceInfo.TYPE_USB_DEVICE -> Triple(
                    d.productName?.toString()?.takeIf { it.isNotBlank() } ?: "USB Audio",
                    "usb",
                    true
                )
                AudioDeviceInfo.TYPE_BUILTIN_SPEAKER -> Triple(
                    "Loa điện thoại",
                    "builtInSpeaker",
                    false
                )
                else -> continue
            }

            if (deviceList.none { it["id"] == d.id }) {
                deviceList.add(
                    mapOf(
                        "id" to d.id,
                        "name" to label,
                        "portType" to portType,
                        "isExternal" to external,
                        "isSelected" to (d.id == currentCommId)
                    )
                )
            }

            if (external && !isExternal) {
                isExternal = true
                activeName = label
                activePort = portType
                activeId = d.id
            } else if (!external && activeId == -1) {
                activeName = label
                activePort = portType
                activeId = d.id
            }
        }

        if (deviceList.isEmpty()) {
            deviceList.add(
                mapOf(
                    "id" to 0,
                    "name" to "Loa điện thoại",
                    "portType" to "builtInSpeaker",
                    "isExternal" to false,
                    "isSelected" to true
                )
            )
        }

        return mapOf(
            "isExternal" to isExternal,
            "name" to activeName,
            "portType" to activePort,
            "activeDeviceId" to activeId,
            "devices" to deviceList
        )
    }

    private fun selectAudioOutputDevice(deviceId: Int): Boolean {
        val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            if (deviceId <= 0) {
                am.clearCommunicationDevice()
                return true
            }
            val target = am.getDevices(AudioManager.GET_DEVICES_OUTPUTS)
                .firstOrNull { it.id == deviceId }
            if (target != null) {
                return try {
                    am.setCommunicationDevice(target)
                } catch (_: Throwable) {
                    false
                }
            }
        } else {
            @Suppress("DEPRECATION")
            am.isSpeakerphoneOn = deviceId <= 0
            return true
        }
        return false
    }

    private fun openSystemVolumeOrOutputPanel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            try {
                val intent = Intent(Settings.Panel.ACTION_VOLUME).apply {
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                }
                startActivity(intent)
                return
            } catch (_: Throwable) {}
        }
        try {
            val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
            am.adjustStreamVolume(
                AudioManager.STREAM_MUSIC,
                AudioManager.ADJUST_SAME,
                AudioManager.FLAG_SHOW_UI
            )
        } catch (_: Throwable) {}
    }

    override fun onDestroy() {
        // Keep KhangAndroidDspCenter active for background AudioService playback
        super.onDestroy()
    }
}
