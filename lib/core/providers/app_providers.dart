import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/media_channel.dart';
import '../models/source_config.dart';
import '../models/work.dart';
import '../storage/omni_database.dart';
import '../storage/settings_repository.dart';

final settingsRepositoryProvider = Provider<SettingsRepository>(
  (_) => SettingsRepository(),
);

class OmniSettingsNotifier extends StateNotifier<OmniSettings> {
  final SettingsRepository _repo;

  OmniSettingsNotifier(
    this._repo, {
    OmniSettings initial = const OmniSettings(),
    bool autoLoad = true,
  }) : super(initial) {
    if (autoLoad) {
      _load();
    }
  }

  Future<void> _load() async {
    state = await _repo.load();
  }

  Future<void> update(OmniSettings Function(OmniSettings current) updater) async {
    final next = updater(state);
    state = next;
    await _repo.save(next);
  }
}

final omniSettingsProvider =
    StateNotifierProvider<OmniSettingsNotifier, OmniSettings>((ref) {
  return OmniSettingsNotifier(ref.watch(settingsRepositoryProvider));
});

/// 发现页 & 追更库当前选中的频道（null 代表“全部”）
final selectedChannelProvider = StateProvider<MediaChannel?>((ref) => null);

/// 追更库作品列表
class LibraryWorksNotifier extends StateNotifier<AsyncValue<List<Work>>> {
  LibraryWorksNotifier({
    AsyncValue<List<Work>>? initialState,
    bool autoLoad = true,
  }) : super(initialState ?? const AsyncValue.loading()) {
    if (autoLoad) {
      refresh();
    }
  }

  Future<void> refresh() async {
    try {
      final list = await OmniDatabase.instance.listWorks();
      state = AsyncValue.data(list);
    } catch (e, st) {
      state = AsyncValue.error(e, st);
    }
  }

  Future<void> upsert(Work work) async {
    await OmniDatabase.instance.upsertWork(work);
    await refresh();
  }

  Future<void> remove(String workId) async {
    await OmniDatabase.instance.deleteWork(workId);
    await refresh();
  }
}

final libraryWorksProvider =
    StateNotifierProvider<LibraryWorksNotifier, AsyncValue<List<Work>>>((ref) {
  return LibraryWorksNotifier();
});

/// 已安装的源列表
class SourcesNotifier extends StateNotifier<AsyncValue<List<SourceConfig>>> {
  SourcesNotifier({
    AsyncValue<List<SourceConfig>>? initialState,
    bool autoLoad = true,
  }) : super(initialState ?? const AsyncValue.loading()) {
    if (autoLoad) {
      refresh();
    }
  }

  Future<void> refresh() async {
    try {
      final list = await OmniDatabase.instance.listSources();
      state = AsyncValue.data(list);
    } catch (e, st) {
      state = AsyncValue.error(e, st);
    }
  }

  Future<void> upsert(SourceConfig source) async {
    await OmniDatabase.instance.upsertSource(source);
    await refresh();
  }

  Future<void> toggleEnabled(SourceConfig source) async {
    await OmniDatabase.instance.upsertSource(
      source.copyWith(
        enabled: !source.enabled,
        updatedAtMs: DateTime.now().millisecondsSinceEpoch,
      ),
    );
    await refresh();
  }

  /// 卸载（删除）一条已安装源
  Future<void> remove(SourceConfig source) async {
    await OmniDatabase.instance.deleteSource(source.id);
    await refresh();
  }
}

final sourcesProvider =
    StateNotifierProvider<SourcesNotifier, AsyncValue<List<SourceConfig>>>(
        (ref) {
  return SourcesNotifier();
});
