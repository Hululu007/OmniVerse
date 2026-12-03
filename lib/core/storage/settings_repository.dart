import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/app_update_service.dart';

/// 应用本地偏好与凭证设置（注意：API Key 与隐私锁哈希仅存本机，不随云同步上传）
class OmniSettings {
  final String tmdbReadToken;
  final String dandanAppId;
  final String dandanAppSecret;
  final String anime4kMode; // off | fast | hq
  final bool autoCheckUpdate;
  final String updateFeedUrl;
  final bool appLockEnabled;
  final bool lockOnBackground;
  final String appLockPinHash;
  final String syncGistToken;
  final String syncGistId;

  const OmniSettings({
    this.tmdbReadToken = '',
    this.dandanAppId = '',
    this.dandanAppSecret = '',
    this.anime4kMode = 'off',
    this.autoCheckUpdate = true,
    this.updateFeedUrl = kDefaultUpdateFeedUrl,
    this.appLockEnabled = false,
    this.lockOnBackground = true,
    this.appLockPinHash = '',
    this.syncGistToken = '',
    this.syncGistId = '',
  });

  OmniSettings copyWith({
    String? tmdbReadToken,
    String? dandanAppId,
    String? dandanAppSecret,
    String? anime4kMode,
    bool? autoCheckUpdate,
    String? updateFeedUrl,
    bool? appLockEnabled,
    bool? lockOnBackground,
    String? appLockPinHash,
    String? syncGistToken,
    String? syncGistId,
  }) {
    return OmniSettings(
      tmdbReadToken: tmdbReadToken ?? this.tmdbReadToken,
      dandanAppId: dandanAppId ?? this.dandanAppId,
      dandanAppSecret: dandanAppSecret ?? this.dandanAppSecret,
      anime4kMode: anime4kMode ?? this.anime4kMode,
      autoCheckUpdate: autoCheckUpdate ?? this.autoCheckUpdate,
      updateFeedUrl: updateFeedUrl ?? this.updateFeedUrl,
      appLockEnabled: appLockEnabled ?? this.appLockEnabled,
      lockOnBackground: lockOnBackground ?? this.lockOnBackground,
      appLockPinHash: appLockPinHash ?? this.appLockPinHash,
      syncGistToken: syncGistToken ?? this.syncGistToken,
      syncGistId: syncGistId ?? this.syncGistId,
    );
  }

  Map<String, dynamic> toJson() => {
        'tmdbReadToken': tmdbReadToken,
        'dandanAppId': dandanAppId,
        'dandanAppSecret': dandanAppSecret,
        'anime4kMode': anime4kMode,
        'autoCheckUpdate': autoCheckUpdate,
        'updateFeedUrl': updateFeedUrl,
        'appLockEnabled': appLockEnabled,
        'lockOnBackground': lockOnBackground,
        'appLockPinHash': appLockPinHash,
        'syncGistToken': syncGistToken,
        'syncGistId': syncGistId,
      };

  factory OmniSettings.fromJson(Map<String, dynamic> json) {
    return OmniSettings(
      tmdbReadToken: (json['tmdbReadToken'] ?? '').toString(),
      dandanAppId: (json['dandanAppId'] ?? '').toString(),
      dandanAppSecret: (json['dandanAppSecret'] ?? '').toString(),
      anime4kMode: (json['anime4kMode'] ?? 'off').toString(),
      autoCheckUpdate: json['autoCheckUpdate'] as bool? ?? true,
      updateFeedUrl: (json['updateFeedUrl'] ?? kDefaultUpdateFeedUrl).toString(),
      appLockEnabled: json['appLockEnabled'] as bool? ?? false,
      lockOnBackground: json['lockOnBackground'] as bool? ?? true,
      appLockPinHash: (json['appLockPinHash'] ?? '').toString(),
      syncGistToken: (json['syncGistToken'] ?? '').toString(),
      syncGistId: (json['syncGistId'] ?? '').toString(),
    );
  }
}

class SettingsRepository {
  static const _keySettings = 'omniverse_settings_v1';

  Future<OmniSettings> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_keySettings);
    if (raw == null || raw.isEmpty) return const OmniSettings();
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return OmniSettings.fromJson(decoded);
      }
    } catch (_) {}
    return const OmniSettings();
  }

  Future<void> save(OmniSettings settings) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keySettings, jsonEncode(settings.toJson()));
  }
}
