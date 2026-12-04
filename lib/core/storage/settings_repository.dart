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

  /// AI 双语字幕（OpenAI 兼容 Chat API），仅存本机、严禁云同步
  final String aiApiBaseUrl;
  final String aiApiKey;
  final String aiModel;

  /// 已订阅的规则仓库索引地址列表（按用户添加顺序，去重保存）
  final List<String> ruleRepos;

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
    this.aiApiBaseUrl = '',
    this.aiApiKey = '',
    this.aiModel = 'gpt-4o-mini',
    this.ruleRepos = const [],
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
    String? aiApiBaseUrl,
    String? aiApiKey,
    String? aiModel,
    List<String>? ruleRepos,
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
      aiApiBaseUrl: aiApiBaseUrl ?? this.aiApiBaseUrl,
      aiApiKey: aiApiKey ?? this.aiApiKey,
      aiModel: aiModel ?? this.aiModel,
      ruleRepos: ruleRepos ?? this.ruleRepos,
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
        'aiApiBaseUrl': aiApiBaseUrl,
        'aiApiKey': aiApiKey,
        'aiModel': aiModel,
        'ruleRepos': ruleRepos,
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
      aiApiBaseUrl: (json['aiApiBaseUrl'] ?? '').toString(),
      aiApiKey: (json['aiApiKey'] ?? '').toString(),
      aiModel: (json['aiModel'] ?? 'gpt-4o-mini').toString(),
      ruleRepos: _parseRuleRepos(json['ruleRepos']),
    );
  }

  /// 旧版设置 JSON 没有 ruleRepos 字段，统一容错为空列表
  static List<String> _parseRuleRepos(dynamic raw) {
    if (raw is! List) return const [];
    final result = <String>[];
    for (final item in raw) {
      final url = item?.toString().trim() ?? '';
      if (url.isEmpty) continue;
      if (!result.contains(url)) result.add(url);
    }
    return result;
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
