import 'dart:async';
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

/// Zero-dependency artwork color extractor replacing discontinued `palette_generator`.
/// Returns `[dominant, vibrant, darkMuted]`.
class ArtworkColorExtractor {
  static const List<Color> fallbackColors = [
    Color(0xFF0E2B40),
    Color(0xFF1D4E6B),
    Color(0xFF09090B),
  ];

  /// Computes `[dominant, vibrant, darkMuted]` from a raw RGBA byte buffer.
  static List<Color> extractFromRgbaBytes(Uint8List rgba, int pixelCount) {
    if (pixelCount <= 0 || rgba.length < pixelCount * 4) {
      return fallbackColors;
    }

    int sumR = 0;
    int sumG = 0;
    int sumB = 0;
    int visibleCount = 0;

    // 12 hue buckets (30° each) to locate the richest vibrant accent color.
    final bucketCount = List<int>.filled(12, 0);
    final bucketScore = List<double>.filled(12, 0.0);
    final bucketR = List<int>.filled(12, 0);
    final bucketG = List<int>.filled(12, 0);
    final bucketB = List<int>.filled(12, 0);

    for (var i = 0; i < pixelCount; i++) {
      final offset = i * 4;
      final a = rgba[offset + 3];
      if (a < 128) continue;
      final r = rgba[offset];
      final g = rgba[offset + 1];
      final b = rgba[offset + 2];

      sumR += r;
      sumG += g;
      sumB += b;
      visibleCount++;

      final hsv = HSVColor.fromColor(Color.fromARGB(255, r, g, b));
      final sat = hsv.saturation;
      final val = hsv.value;
      if (sat < 0.18 || val < 0.16 || val > 0.96) continue;

      final bucket = ((hsv.hue % 360.0) / 30.0).floor().clamp(0, 11);
      final weight = sat * sat * (0.4 + val * 0.6);
      bucketCount[bucket]++;
      bucketScore[bucket] += weight;
      bucketR[bucket] += r;
      bucketG[bucket] += g;
      bucketB[bucket] += b;
    }

    if (visibleCount == 0) {
      return fallbackColors;
    }

    final dominant = Color.fromARGB(
      255,
      (sumR / visibleCount).round().clamp(0, 255),
      (sumG / visibleCount).round().clamp(0, 255),
      (sumB / visibleCount).round().clamp(0, 255),
    );

    var bestBucket = -1;
    var bestScore = 0.0;
    for (var b = 0; b < 12; b++) {
      if (bucketCount[b] > 0 && bucketScore[b] > bestScore) {
        bestScore = bucketScore[b];
        bestBucket = b;
      }
    }

    final Color vibrant;
    if (bestBucket >= 0) {
      final n = bucketCount[bestBucket];
      vibrant = Color.fromARGB(
        255,
        (bucketR[bestBucket] / n).round().clamp(0, 255),
        (bucketG[bestBucket] / n).round().clamp(0, 255),
        (bucketB[bestBucket] / n).round().clamp(0, 255),
      );
    } else {
      vibrant = dominant;
    }

    final domHsl = HSLColor.fromColor(dominant);
    final darkMuted = domHsl
        .withSaturation((domHsl.saturation * 0.55).clamp(0.0, 0.45))
        .withLightness((domHsl.lightness * 0.22).clamp(0.04, 0.14))
        .toColor();

    return [dominant, vibrant, darkMuted];
  }

  static Future<List<Color>> extractFromImageProvider(
    ImageProvider provider, {
    Duration timeout = const Duration(seconds: 4),
  }) async {
    final resized = ResizeImage(provider, width: 24, height: 24);
    final stream = resized.resolve(const ImageConfiguration(size: Size(24, 24)));
    final completer = Completer<ui.Image?>();

    late final ImageStreamListener listener;
    listener = ImageStreamListener(
      (ImageInfo info, bool _) {
        if (!completer.isCompleted) {
          completer.complete(info.image.clone());
        }
        info.dispose();
      },
      onError: (_, __) {
        if (!completer.isCompleted) completer.complete(null);
      },
    );

    stream.addListener(listener);
    ui.Image? image;
    try {
      image = await completer.future.timeout(timeout, onTimeout: () => null);
      if (image == null) return fallbackColors;
      final byteData =
          await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (byteData == null) return fallbackColors;
      final bytes = byteData.buffer.asUint8List(
        byteData.offsetInBytes,
        byteData.lengthInBytes,
      );
      return extractFromRgbaBytes(bytes, image.width * image.height);
    } catch (_) {
      return fallbackColors;
    } finally {
      stream.removeListener(listener);
      image?.dispose();
    }
  }
}
