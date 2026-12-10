import 'dart:convert';
import 'dart:io';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import '../utils/app_strings.dart';

class AppUpdateInfo {
  final String version;
  final int buildNumber;
  final String releaseDate;
  final String releaseNotes;
  final String androidUrl;
  final String iosUrl;
  final String altStoreSourceUrl;

  const AppUpdateInfo({
    required this.version,
    required this.buildNumber,
    required this.releaseDate,
    required this.releaseNotes,
    required this.androidUrl,
    required this.iosUrl,
    required this.altStoreSourceUrl,
  });

  factory AppUpdateInfo.fromJson(Map<String, dynamic> json) {
    return AppUpdateInfo(
      version: (json['version'] ?? '').toString().trim(),
      buildNumber: (json['buildNumber'] is num)
          ? (json['buildNumber'] as num).toInt()
          : int.tryParse((json['buildNumber'] ?? '0').toString()) ?? 0,
      releaseDate: (json['releaseDate'] ?? '').toString().trim(),
      releaseNotes: (json['releaseNotes'] ?? '').toString().trim(),
      androidUrl: (json['androidUrl'] ??
              'https://khangmusic-web.vercel.app/downloads/KhangMusic.apk')
          .toString()
          .trim(),
      iosUrl: (json['iosUrl'] ??
              'https://github.com/Kang210706/khangamnhac-ios/releases/tag/ios-latest')
          .toString()
          .trim(),
      altStoreSourceUrl: (json['altStoreSourceUrl'] ??
              AppUpdateService.altStoreSourceUrl)
          .toString()
          .trim(),
    );
  }
}

class AppUpdateService {
  AppUpdateService._();
  static final AppUpdateService instance = AppUpdateService._();

  static const String currentVersion = '3.5.0';
  static const int currentBuildNumber = 10;
  static const String versionFeedUrl =
      'https://khangmusic-web.vercel.app/version.json';
  static const String altStoreSourceUrl =
      'https://khangmusic-web.vercel.app/altstore.json';
  static const String _kSkippedVersionKey = 'khang_skipped_update_version';

  static bool isNewerVersion(
    String remoteVersion,
    int remoteBuild, {
    String localVersion = currentVersion,
    int localBuild = currentBuildNumber,
  }) {
    final remoteParts = _parseVersionParts(remoteVersion);
    final localParts = _parseVersionParts(localVersion);
    for (int i = 0; i < 3; i++) {
      if (remoteParts[i] != localParts[i]) {
        return remoteParts[i] > localParts[i];
      }
    }
    return remoteBuild > localBuild;
  }

  static List<int> _parseVersionParts(String version) {
    final clean = version.trim().replaceFirst(RegExp(r'^v', caseSensitive: false), '');
    final segments = clean.split('.');
    return List<int>.generate(3, (index) {
      if (index >= segments.length) return 0;
      final digits = RegExp(r'\d+').firstMatch(segments[index])?.group(0);
      return int.tryParse(digits ?? '0') ?? 0;
    });
  }

  Future<AppUpdateInfo?> checkForUpdate({bool respectSkipped = true}) async {
    final result = await checkForUpdateDetailed(respectSkipped: respectSkipped);
    return result.update;
  }

  Future<({AppUpdateInfo? update, String? error})> checkForUpdateDetailed({
    bool respectSkipped = false,
  }) async {
    try {
      final response = await http
          .get(
            Uri.parse(versionFeedUrl),
            headers: const {'Cache-Control': 'no-cache'},
          )
          .timeout(const Duration(seconds: 6));
      if (response.statusCode != 200) {
        return (
          update: null,
          error: tr(
            'Máy chủ phản hồi lỗi (${response.statusCode}).',
            'Server returned error (${response.statusCode}).',
          ),
        );
      }
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is! Map<String, dynamic>) {
        return (
          update: null,
          error: tr(
            'Dữ liệu phiên bản không hợp lệ.',
            'Invalid version metadata.',
          ),
        );
      }
      final info = AppUpdateInfo.fromJson(decoded);
      if (info.version.isEmpty) {
        return (
          update: null,
          error: tr(
            'Không đọc được số phiên bản mới.',
            'Could not read remote version number.',
          ),
        );
      }
      if (!isNewerVersion(info.version, info.buildNumber)) {
        return (update: null, error: null);
      }
      if (respectSkipped) {
        final prefs = await SharedPreferences.getInstance();
        final skipped = prefs.getString(_kSkippedVersionKey);
        if (skipped == '${info.version}+${info.buildNumber}') {
          return (update: null, error: null);
        }
      }
      return (update: info, error: null);
    } catch (_) {
      return (
        update: null,
        error: tr(
          'Không thể kết nối máy chủ kiểm tra cập nhật.',
          'Unable to reach update server.',
        ),
      );
    }
  }

  Future<void> skipVersion(AppUpdateInfo info) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _kSkippedVersionKey,
      '${info.version}+${info.buildNumber}',
    );
  }

  Future<bool> openUpdateDownload(AppUpdateInfo info) async {
    final target = Platform.isAndroid ? info.androidUrl : info.iosUrl;
    final uri = Uri.tryParse(target);
    if (uri == null) return false;
    return launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  Future<bool> openAltStoreSource() async {
    final deepLink = Uri.parse(
      'altstore://source?url=${Uri.encodeComponent(altStoreSourceUrl)}',
    );
    try {
      if (await canLaunchUrl(deepLink)) {
        return await launchUrl(deepLink, mode: LaunchMode.externalApplication);
      }
    } catch (_) {}
    final fallback = Uri.parse(altStoreSourceUrl);
    return launchUrl(fallback, mode: LaunchMode.externalApplication);
  }

  static Future<void> showUpdateDialog(
    BuildContext context,
    AppUpdateInfo info,
  ) async {
    await showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (dialogCtx) {
        final theme = Theme.of(dialogCtx);
        final isDark = theme.brightness == Brightness.dark;
        final bg = isDark ? const Color(0xFF141820) : Colors.white;
        final border = isDark
            ? Colors.white.withValues(alpha: 0.12)
            : Colors.black.withValues(alpha: 0.1);
        final textPrimary = isDark ? Colors.white : const Color(0xFF111827);
        final textSecondary =
            isDark ? const Color(0xFF9CA3AF) : const Color(0xFF4B5563);
        const accent = Color(0xFF38BDF8);

        return AlertDialog(
          backgroundColor: bg,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: BorderSide(color: border),
          ),
          titlePadding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
          contentPadding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
          actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: accent.withValues(alpha: 0.35)),
                ),
                child: Text(
                  'v$currentVersion → v${info.version}',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: accent,
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  const Icon(
                    CupertinoIcons.arrow_down_circle_fill,
                    color: accent,
                    size: 22,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      tr('Có bản cập nhật mới', 'Update Available'),
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        color: textPrimary,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (info.releaseDate.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    '${tr('Phát hành', 'Released')}: ${info.releaseDate}',
                    style: TextStyle(
                      fontSize: 12,
                      color: textSecondary,
                    ),
                  ),
                ),
              if (info.releaseNotes.isNotEmpty)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: isDark
                        ? Colors.white.withValues(alpha: 0.05)
                        : Colors.black.withValues(alpha: 0.04),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: border),
                  ),
                  child: Text(
                    info.releaseNotes,
                    style: TextStyle(
                      fontSize: 13.5,
                      height: 1.45,
                      color: textPrimary,
                    ),
                  ),
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () async {
                await instance.skipVersion(info);
                if (dialogCtx.mounted) Navigator.of(dialogCtx).pop();
              },
              child: Text(
                tr('Bỏ qua bản này', 'Skip this version'),
                style: TextStyle(color: textSecondary, fontSize: 13),
              ),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialogCtx).pop(),
              child: Text(
                tr('Để sau', 'Later'),
                style: TextStyle(color: textPrimary, fontWeight: FontWeight.w600),
              ),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: accent,
                foregroundColor: const Color(0xFF071019),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              onPressed: () async {
                Navigator.of(dialogCtx).pop();
                await instance.openUpdateDownload(info);
              },
              child: Text(
                tr('Cập nhật ngay', 'Update now'),
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
          ],
        );
      },
    );
  }
}
