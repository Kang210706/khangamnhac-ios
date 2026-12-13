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
import android.provider.MediaStore
import android.provider.Settings
import android.util.Log
import androidx.core.content.FileProvider
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.ln
import kotlin.math.roundToInt
import kotlin.math.sin

class MainActivity : AudioServiceActivity() {
    companion object {
        private const val TAG = "KhangDSP"
        private const val DSP_CHANNEL = "khang_music/dsp"
        private const val ROUTE_CHANNEL = "khang_music/audio_route"
        private const val PHOTO_SAVER_CHANNEL = "khang_music/photo_saver"
        private const val SHARE_CHANNEL = "khang_music/share"
        private val DP_CUTOFFS_HZ = floatArrayOf(
            45f, 90f, 180f, 355f, 710f, 1400f, 2800f, 5600f, 11200f, 20000f
        )
        private val DESKTOP_FREQS_HZ = doubleArrayOf(
            32.0, 64.0, 125.0, 250.0, 500.0,
            1000.0, 2000.0, 4000.0, 8000.0, 16000.0
        )
    }

    private data class SessionEffects(
        var dynamicsProcessing: DynamicsProcessing? = null,
        var equalizer: Equalizer? = null,
        var bassBoost: BassBoost? = null,
        var virtualizer: Virtualizer? = null,
        var envReverb: EnvironmentalReverb? = null,
        var presetReverb: PresetReverb? = null,
        var loudnessEnhancer: LoudnessEnhancer? = null
    )

    private val sessionMap = mutableMapOf<Int, SessionEffects>()
    private val mainHandler = Handler(Looper.getMainLooper())
    private var audio8DLfoRunnable: Runnable? = null
    private var audio8DAngle = 0.0
    private var audio8DLfoActive = false

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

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

                        val status = applyDspToSession(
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
                        releaseAllEffects()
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

    private fun applyDspToSession(
        sessionId: Int,
        eqEnabled: Boolean,
        eqBandsDb: List<Double>,
        reverbEnabled: Boolean,
        reverbMode: String,
        bassBoostStrength: Int,
        audio8DEnabled: Boolean,
        loudnessGainMb: Int
    ): Map<String, Any?> {
        if (!sessionMap.containsKey(sessionId) && sessionMap.size >= 2) {
            pruneOldSessions(keepSessionId = sessionId)
        }
        val fx = sessionMap.getOrPut(sessionId) { SessionEffects() }
        val errors = mutableListOf<String>()
        var dpActive = false
        var eqActive = false
        var reverbActive = false
        var appliedReverbLevel = -9000
        var appliedDecayTime = 0
        var bassActive = false
        var virtualizerActive = false
        var loudnessActive = false

        // 1. True 10-band DynamicsProcessing PreEq + PostEq + Bass Shelf + Limiter + 8D Panning Host (API 28+)
        val preEqActive = eqEnabled || bassBoostStrength > 0
        val postEqActive = reverbEnabled || audio8DEnabled
        val needDp = Build.VERSION.SDK_INT >= Build.VERSION_CODES.P &&
            (preEqActive || postEqActive || loudnessGainMb > 0)
        var preEqReadback = false
        var postEqReadback = false
        var band0Db = 0f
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
                    val baseGainDb = (loudnessGainMb / 100.0f).coerceIn(0f, 12f)
                    if (!audio8DEnabled) {
                        dp.setInputGainAllChannelsTo(baseGainDb)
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

                    val postEq = DynamicsProcessing.Eq(true, postEqActive, 10)
                    val revContour: FloatArray = when {
                        reverbEnabled && reverbMode == "hall" ->
                            floatArrayOf(2.5f, 3.0f, 2.5f, 1.5f, 0.5f, -0.5f, -1.5f, -2.5f, -3.5f, -4.5f)
                        reverbEnabled && reverbMode == "plate" ->
                            floatArrayOf(0.5f, 1.0f, 1.5f, 2.0f, 2.5f, 3.0f, 3.0f, 2.0f, 1.0f, 0.0f)
                        reverbEnabled ->
                            floatArrayOf(1.5f, 2.0f, 1.5f, 1.0f, 0.5f, 0.0f, -0.8f, -1.5f, -2.2f, -3.0f)
                        else -> FloatArray(10) { 0f }
                    }
                    for (b in 0 until 10) {
                        var gain = revContour[b]
                        if (audio8DEnabled) {
                            gain += when (b) {
                                7 -> -2.0f
                                8 -> -3.0f
                                9 -> -3.5f
                                else -> 0f
                            }
                        }
                        val pBand = postEq.getBand(b)
                        pBand.isEnabled = postEqActive
                        pBand.cutoffFrequency = DP_CUTOFFS_HZ[b]
                        pBand.gain = gain.coerceIn(-15f, 15f)
                    }
                    dp.setPostEqAllChannelsTo(postEq)

                    val limiter = DynamicsProcessing.Limiter(
                        true,
                        true,
                        0,
                        1.0f,
                        50.0f,
                        4.0f,
                        -0.5f,
                        0.0f
                    )
                    dp.setLimiterAllChannelsTo(limiter)
                    dp.enabled = preEqActive || postEqActive || loudnessGainMb > 0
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

        // Universal hardware Equalizer (always active whenever EQ, Bass Boost, or Reverb is enabled)
        val hwEqActive = eqEnabled || bassBoostStrength > 0 || reverbEnabled
        try {
            if (fx.equalizer == null && hwEqActive) {
                fx.equalizer = Equalizer(100, sessionId)
            }
            fx.equalizer?.let { eq ->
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
                    if (reverbEnabled) {
                        db += when (reverbMode) {
                            "hall" -> if (centerHz <= 250.0) 2.5 else if (centerHz >= 4000.0) -2.5 else 0.0
                            "plate" -> if (centerHz >= 1000.0 && centerHz <= 8000.0) 2.5 else 0.0
                            else -> if (centerHz <= 250.0) 1.5 else if (centerHz >= 4000.0) -1.5 else 0.0
                        }
                    }
                    val targetMb = (db.coerceIn(-15.0, 15.0) * 100.0).roundToInt().coerceIn(minMb, maxMb)
                    eq.setBandLevel(b.toShort(), targetMb.toShort())
                }
                eq.enabled = hwEqActive
                eqActive = eq.enabled
            }
        } catch (e: Throwable) {
            errors.add("EQ:${e.message}")
            Log.w(TAG, "Equalizer failed on session=$sessionId: ${e.message}")
        }

        // 2. Insert EnvironmentalReverb (with PresetReverb fallback for devices without EnvironmentalReverb)
        val effectiveReverbEnabled = reverbEnabled || audio8DEnabled
        val effectiveReverbMode = if (reverbEnabled) reverbMode else "room"
        try {
            if (fx.envReverb == null && effectiveReverbEnabled) {
                fx.envReverb = EnvironmentalReverb(100, sessionId)
            }
            fx.envReverb?.let { rev ->
                if (effectiveReverbEnabled) {
                    when (effectiveReverbMode) {
                        "hall" -> {
                            rev.roomLevel = 0.toShort()
                            rev.roomHFLevel = (-100).toShort()
                            rev.decayTime = 4200
                            rev.decayHFRatio = 900.toShort()
                            rev.reflectionsLevel = 900.toShort()
                            rev.reflectionsDelay = 45
                            rev.reverbLevel = 2000.toShort()
                            rev.reverbDelay = 65
                            rev.diffusion = 1000.toShort()
                            rev.density = 1000.toShort()
                            appliedReverbLevel = 2000
                            appliedDecayTime = 4200
                        }
                        "plate" -> {
                            rev.roomLevel = 0.toShort()
                            rev.roomHFLevel = 0.toShort()
                            rev.decayTime = 2800
                            rev.decayHFRatio = 1000.toShort()
                            rev.reflectionsLevel = 700.toShort()
                            rev.reflectionsDelay = 14
                            rev.reverbLevel = 1700.toShort()
                            rev.reverbDelay = 24
                            rev.diffusion = 1000.toShort()
                            rev.density = 1000.toShort()
                            appliedReverbLevel = 1700
                            appliedDecayTime = 2800
                        }
                        else -> {
                            rev.roomLevel = 0.toShort()
                            rev.roomHFLevel = (-250).toShort()
                            rev.decayTime = 1800
                            rev.decayHFRatio = 750.toShort()
                            rev.reflectionsLevel = 500.toShort()
                            rev.reflectionsDelay = 22
                            rev.reverbLevel = if (reverbEnabled) 1300.toShort() else 650.toShort()
                            rev.reverbDelay = 32
                            rev.diffusion = 900.toShort()
                            rev.density = 900.toShort()
                            appliedReverbLevel = if (reverbEnabled) 1300 else 650
                            appliedDecayTime = 1800
                        }
                    }
                    rev.enabled = true
                    reverbActive = rev.enabled
                } else {
                    rev.roomLevel = (-9000).toShort()
                    rev.reverbLevel = (-9000).toShort()
                    rev.enabled = false
                }
            }
        } catch (e: Throwable) {
            errors.add("Rev:${e.message}")
            Log.w(TAG, "EnvironmentalReverb failed on session=$sessionId: ${e.message}")
        }

        if (effectiveReverbEnabled && !reverbActive) {
            try {
                if (fx.presetReverb == null) {
                    fx.presetReverb = PresetReverb(100, sessionId)
                }
                fx.presetReverb?.let { pr ->
                    pr.preset = when (effectiveReverbMode) {
                        "hall" -> PresetReverb.PRESET_LARGEHALL
                        "plate" -> PresetReverb.PRESET_PLATE
                        else -> PresetReverb.PRESET_MEDIUMROOM
                    }
                    pr.enabled = true
                    reverbActive = pr.enabled
                }
            } catch (e: Throwable) {
                errors.add("PresetRev:${e.message}")
            }
        } else if (!effectiveReverbEnabled) {
            try { fx.presetReverb?.enabled = false } catch (_: Throwable) {}
        }

        // 3. BassBoost (0..1000)
        try {
            if (fx.bassBoost == null && bassBoostStrength > 0) {
                fx.bassBoost = BassBoost(100, sessionId)
            }
            fx.bassBoost?.let { bb ->
                val clamped = bassBoostStrength.coerceIn(0, 1000)
                if (bb.strengthSupported) {
                    bb.setStrength(clamped.toShort())
                }
                bb.enabled = clamped > 0
                bassActive = bb.enabled
            }
        } catch (e: Throwable) {
            errors.add("Bass:${e.message}")
            Log.w(TAG, "BassBoost failed on session=$sessionId: ${e.message}")
        }

        // 4. Virtualizer (8D / Spatial Audio) + Real Stereo Auto-Pan LFO via DynamicsProcessing
        try {
            if (fx.virtualizer == null && audio8DEnabled) {
                fx.virtualizer = Virtualizer(100, sessionId)
            }
            fx.virtualizer?.let { virt ->
                if (virt.strengthSupported) {
                    virt.setStrength(if (audio8DEnabled) 1000.toShort() else 0.toShort())
                }
                virt.enabled = audio8DEnabled
                virtualizerActive = virt.enabled
            }
        } catch (e: Throwable) {
            errors.add("Virt:${e.message}")
            Log.w(TAG, "Virtualizer failed on session=$sessionId: ${e.message}")
        }

        val baseGainDb = (loudnessGainMb / 100.0f).coerceIn(0f, 12f)
        if (audio8DEnabled && Build.VERSION.SDK_INT >= Build.VERSION_CODES.P && fx.dynamicsProcessing != null) {
            startAudio8DLfo(sessionId, baseGainDb)
        } else {
            stopAudio8DLfo()
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                try {
                    fx.dynamicsProcessing?.setInputGainAllChannelsTo(baseGainDb)
                } catch (_: Throwable) {}
            }
        }

        // 5. LoudnessEnhancer (0..1200 mB)
        try {
            if (fx.loudnessEnhancer == null && loudnessGainMb > 0) {
                fx.loudnessEnhancer = LoudnessEnhancer(sessionId)
            }
            fx.loudnessEnhancer?.let { le ->
                le.setTargetGain(loudnessGainMb.coerceIn(0, 1200))
                le.enabled = loudnessGainMb > 0
                loudnessActive = le.enabled
            }
        } catch (e: Throwable) {
            errors.add("Loud:${e.message}")
            Log.w(TAG, "LoudnessEnhancer failed on session=$sessionId: ${e.message}")
        }

        Log.i(
            TAG,
            "sessionId=$sessionId dpActive=$dpActive preEqEnabled=$preEqReadback postEqEnabled=$postEqReadback band0Db=$band0Db eqActive=$eqActive reverbActive=$reverbActive($effectiveReverbMode level=$appliedReverbLevel decay=$appliedDecayTime) bassActive=$bassActive($bassBoostStrength) virtualizerActive=$virtualizerActive audio8DLfoActive=$audio8DLfoActive loudnessActive=$loudnessActive($loudnessGainMb) errors=$errors"
        )

        return mapOf(
            "ok" to errors.isEmpty(),
            "sessionId" to sessionId,
            "dpActive" to dpActive,
            "preEqEnabled" to preEqReadback,
            "postEqEnabled" to postEqReadback,
            "band0Db" to band0Db,
            "eqActive" to (eqActive || preEqReadback),
            "reverbActive" to (reverbActive || (postEqReadback && reverbEnabled)),
            "reverbLevel" to appliedReverbLevel,
            "decayTime" to appliedDecayTime,
            "bassActive" to (bassActive || (preEqReadback && bassBoostStrength > 0)),
            "virtualizerActive" to virtualizerActive,
            "audio8DLfoActive" to audio8DLfoActive,
            "loudnessActive" to loudnessActive,
            "errors" to errors
        )
    }

    private fun startAudio8DLfo(sessionId: Int, baseGainDb: Float) {
        stopAudio8DLfo()
        audio8DLfoActive = true
        var loggedSample = false
        val runnable = object : Runnable {
            override fun run() {
                if (!audio8DLfoActive) return
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                    val dp = sessionMap[sessionId]?.dynamicsProcessing
                    if (dp != null && dp.enabled) {
                        // Smooth 6.0-second 360-degree L/R equal-power panning orbit (-24 dB sweep)
                        audio8DAngle = (audio8DAngle + (2.0 * PI * 0.05 / 6.0)) % (2.0 * PI)
                        val pan = sin(audio8DAngle).toFloat() // -1.0 (left) .. +1.0 (right)
                        val leftGain = baseGainDb - ((pan + 1.0f) * 0.5f) * 24.0f
                        val rightGain = baseGainDb - ((1.0f - pan) * 0.5f) * 24.0f
                        try {
                            dp.setInputGainbyChannel(0, leftGain)
                            dp.setInputGainbyChannel(1, rightGain)
                            val ch0 = dp.getChannelByChannelIndex(0)
                            ch0.inputGain = leftGain
                            dp.setChannelTo(0, ch0)
                            val ch1 = dp.getChannelByChannelIndex(1)
                            ch1.inputGain = rightGain
                            dp.setChannelTo(1, ch1)
                            if (!loggedSample) {
                                loggedSample = true
                                Log.i(TAG, "8D LFO active session=$sessionId ch0Gain=$leftGain ch1Gain=$rightGain")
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

    private fun stopAudio8DLfo() {
        audio8DLfoActive = false
        audio8DLfoRunnable?.let { mainHandler.removeCallbacks(it) }
        audio8DLfoRunnable = null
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

    private fun releaseSessionEffects(fx: SessionEffects) {
        try { fx.dynamicsProcessing?.release() } catch (_: Throwable) {}
        try { fx.equalizer?.release() } catch (_: Throwable) {}
        try { fx.bassBoost?.release() } catch (_: Throwable) {}
        try { fx.virtualizer?.release() } catch (_: Throwable) {}
        try { fx.envReverb?.release() } catch (_: Throwable) {}
        try { fx.presetReverb?.release() } catch (_: Throwable) {}
        try { fx.loudnessEnhancer?.release() } catch (_: Throwable) {}
    }

    private fun pruneOldSessions(keepSessionId: Int) {
        stopAudio8DLfo()
        val staleIds = sessionMap.keys.filter { it != keepSessionId }
        for (id in staleIds) {
            sessionMap.remove(id)?.let { releaseSessionEffects(it) }
        }
    }

    private fun releaseAllEffects() {
        stopAudio8DLfo()
        for ((_, fx) in sessionMap) {
            releaseSessionEffects(fx)
        }
        sessionMap.clear()
    }

    override fun onDestroy() {
        releaseAllEffects()
        super.onDestroy()
    }
}
