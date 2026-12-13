import 'hive_cache_service.dart';
import 'supabase_sync_service.dart';

class AppRemoteConfig {
  final String iosClientVersion;
  final String iosUserAgent;
  final String androidVrClientVersion;
  final bool enableSponsorBlock;
  final bool enableLrclib;
  final List<String> fallbackInvidiousInstances;

  const AppRemoteConfig({
    this.iosClientVersion = '20.10.4',
    this.iosUserAgent =
        'com.google.ios.youtube/20.10.4 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)',
    this.androidVrClientVersion = '1.60.19',
    this.enableSponsorBlock = true,
    this.enableLrclib = true,
    this.fallbackInvidiousInstances = const [],
  });

  factory AppRemoteConfig.fromMap(Map<String, dynamic> map) {
    final rawInstances = map['fallback_invidious_instances'];
    final instances = <String>[];
    if (rawInstances is List) {
      for (final item in rawInstances) {
        final s = item.toString().trim();
        if (s.startsWith('http')) instances.add(s);
      }
    }

    String readString(String key, String fallback) {
      final v = map[key]?.toString().trim() ?? '';
      return v.isNotEmpty ? v : fallback;
    }

    bool readBool(String key, bool fallback) {
      final v = map[key];
      if (v is bool) return v;
      if (v is String) {
        if (v.toLowerCase() == 'true') return true;
        if (v.toLowerCase() == 'false') return false;
      }
      return fallback;
    }

    const defaults = AppRemoteConfig();
    return AppRemoteConfig(
      iosClientVersion: readString(
        'ios_client_version',
        defaults.iosClientVersion,
      ),
      iosUserAgent: readString('ios_user_agent', defaults.iosUserAgent),
      androidVrClientVersion: readString(
        'android_vr_client_version',
        defaults.androidVrClientVersion,
      ),
      enableSponsorBlock: readBool(
        'enable_sponsorblock',
        defaults.enableSponsorBlock,
      ),
      enableLrclib: readBool('enable_lrclib', defaults.enableLrclib),
      fallbackInvidiousInstances: instances,
    );
  }

  Map<String, dynamic> toMap() => {
        'ios_client_version': iosClientVersion,
        'ios_user_agent': iosUserAgent,
        'android_vr_client_version': androidVrClientVersion,
        'enable_sponsorblock': enableSponsorBlock,
        'enable_lrclib': enableLrclib,
        'fallback_invidious_instances': fallbackInvidiousInstances,
      };
}

class RemoteConfigService {
  static AppRemoteConfig _current = const AppRemoteConfig();

  static AppRemoteConfig get current => _current;

  static void loadCachedSync() {
    final cached = HiveCacheService.getRemoteConfigSync();
    if (cached != null) {
      _current = AppRemoteConfig.fromMap(cached);
    }
  }

  static Future<void> refreshFromSupabase() async {
    final sb = SupabaseSyncService.client;
    if (sb == null) return;
    try {
      final rows = await sb
          .from('app_remote_config')
          .select()
          .limit(20)
          .timeout(const Duration(seconds: 4));

      if (rows.isEmpty) return;

      final merged = <String, dynamic>{};
      if (rows.length == 1 && rows.first.containsKey('ios_client_version')) {
        merged.addAll(Map<String, dynamic>.from(rows.first));
      } else {
        for (final row in rows) {
          final key = row['key']?.toString().trim();
          if (key != null && key.isNotEmpty && row.containsKey('value')) {
            merged[key] = row['value'];
          } else if (row.containsKey('ios_client_version')) {
            merged.addAll(Map<String, dynamic>.from(row));
          }
        }
      }

      if (merged.isNotEmpty) {
        _current = AppRemoteConfig.fromMap(merged);
        await HiveCacheService.saveRemoteConfig(_current.toMap());
      }
    } catch (_) {}
  }
}
