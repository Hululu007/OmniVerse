import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:dio/dio.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../core/models/media_channel.dart';
import '../../core/models/progress.dart';
import '../../core/models/source_config.dart';
import '../../core/providers/app_providers.dart';
import '../../core/sources/source_adapter.dart';
import '../../core/sources/source_registry.dart';
import '../../core/storage/omni_database.dart';
import '../../core/theme/omni_theme.dart';
import '../readers/source_switch_sheet.dart';

/// 漫画阅读器：
/// - 向下兼容本地 `.cbz` / `.zip`（[archivePath]）与离线话目录（[localDirectory]）
/// - 在线多话模式（[episodes] + [onResolveEpisode]），支持章节缓存与一键换源
/// - 条漫瀑布流 / 日漫右→左单页 / 双页对开三种模式
class ComicReaderPage extends ConsumerStatefulWidget {
  final String title;
  final String? archivePath;
  final String? localDirectory;
  final String? workId;
  final String? sourceId;
  final List<EpisodeRef> episodes;
  final int initialEpisodeIndex;
  final Future<PlayableResource> Function(EpisodeRef)? onResolveEpisode;
  final List<Uri>? initialPages;
  final Map<String, String> initialHeaders;

  const ComicReaderPage({
    super.key,
    required this.title,
    this.archivePath,
    this.localDirectory,
    this.workId,
    this.sourceId,
    this.episodes = const [],
    this.initialEpisodeIndex = 0,
    this.onResolveEpisode,
    this.initialPages,
    this.initialHeaders = const {},
  });

  @override
  ConsumerState<ComicReaderPage> createState() => _ComicReaderPageState();
}

class _ComicReaderPageState extends ConsumerState<ComicReaderPage> {
  static const String _modeWebtoon = 'webtoon';
  static const String _modeSingle = 'single';
  static const String _modeDouble = 'double';

  final List<Uint8List> _memoryPages = [];
  final List<File> _filePages = [];
  List<Uri> _networkPages = const [];
  Map<String, String> _headers = const {};

  late List<EpisodeRef> _episodes;
  late int _episodeIndex;
  Future<PlayableResource> Function(EpisodeRef)? _resolver;

  bool _loading = true;
  String? _error;
  String _mode = _modeWebtoon;
  bool _modeInitialized = false;
  int _currentPage = 0;
  PageController? _pageController;
  ScrollController? _webtoonController;
  Timer? _progressTimer;
  bool _caching = false;
  double _cacheProgress = 0;
  int _loadToken = 0;
  final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 15),
      receiveTimeout: const Duration(seconds: 40),
    ),
  );

  @override
  void initState() {
    super.initState();
    _episodes = List<EpisodeRef>.of(widget.episodes);
    _episodeIndex = widget.initialEpisodeIndex
        .clamp(0, _episodes.isEmpty ? 0 : _episodes.length - 1)
        .toInt();
    _resolver = widget.onResolveEpisode;
    _headers = Map<String, String>.of(widget.initialHeaders);
    _pageController = PageController();
    _webtoonController = ScrollController()..addListener(_onWebtoonScroll);

    final archivePath = widget.archivePath;
    final localDirectory = widget.localDirectory;
    if (archivePath != null && archivePath.isNotEmpty) {
      _loadArchive(archivePath);
    } else if (localDirectory != null && localDirectory.isNotEmpty) {
      _loadDirectory(localDirectory);
    } else if (_episodes.isNotEmpty) {
      _loadEpisode(_episodeIndex, initialPages: widget.initialPages);
    } else {
      _loading = false;
      _error = '未提供可阅读的漫画内容';
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_modeInitialized) return;
    _modeInitialized = true;
    final width = MediaQuery.sizeOf(context).width;
    if (width >= 900) {
      _mode = _modeDouble;
    }
  }

  @override
  void dispose() {
    _progressTimer?.cancel();
    _pageController?.dispose();
    _webtoonController
      ?..removeListener(_onWebtoonScroll)
      ..dispose();
    super.dispose();
  }

  bool get _hasEpisodes => _episodes.isNotEmpty;

  String get _episodeTitle {
    if (_episodes.isEmpty) return widget.title;
    if (_episodeIndex >= 0 && _episodeIndex < _episodes.length) {
      return _episodes[_episodeIndex].title;
    }
    return widget.title;
  }

  int get _pageCount {
    if (_memoryPages.isNotEmpty) return _memoryPages.length;
    if (_filePages.isNotEmpty) return _filePages.length;
    return _networkPages.length;
  }

  String get _progressWorkId {
    final raw = widget.workId?.trim() ?? '';
    if (raw.isNotEmpty) return raw;
    return 'comic_${_safeId(widget.title)}';
  }

  // ------------------------------------------------------------ 载入

  Future<void> _loadArchive(String path) async {
    try {
      final bytes = await File(path).readAsBytes();
      final archive = ZipDecoder().decodeBytes(bytes);
      final imageFiles = archive.files.where((file) {
        if (!file.isFile) return false;
        final lower = file.name.toLowerCase();
        return lower.endsWith('.jpg') ||
            lower.endsWith('.jpeg') ||
            lower.endsWith('.png') ||
            lower.endsWith('.webp') ||
            lower.endsWith('.gif');
      }).toList()
        ..sort((a, b) => a.name.compareTo(b.name));

      final pages = <Uint8List>[];
      for (final file in imageFiles) {
        final content = file.content;
        if (content is List<int>) {
          pages.add(Uint8List.fromList(content));
        }
      }
      if (!mounted) return;
      setState(() {
        _memoryPages
          ..clear()
          ..addAll(pages);
        _loading = false;
        _currentPage = 0;
        if (_memoryPages.isEmpty) {
          _error = '压缩包内未找到 JPG/PNG/WEBP 漫画图片';
        }
      });
      _scheduleProgress();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '读取漫画包失败：$e';
      });
    }
  }

  Future<void> _loadDirectory(String path) async {
    try {
      final dir = Directory(path);
      if (!await dir.exists()) {
        throw StateError('离线目录不存在');
      }
      final files = await dir
          .list(recursive: true, followLinks: false)
          .where((entity) => entity is File)
          .cast<File>()
          .toList();
      files.sort((a, b) => a.path.compareTo(b.path));
      final images = files.where((file) {
        final lower = file.path.toLowerCase();
        return lower.endsWith('.jpg') ||
            lower.endsWith('.jpeg') ||
            lower.endsWith('.png') ||
            lower.endsWith('.webp') ||
            lower.endsWith('.gif');
      }).toList();
      if (!mounted) return;
      setState(() {
        _filePages
          ..clear()
          ..addAll(images);
        _loading = false;
        _currentPage = 0;
        if (_filePages.isEmpty) _error = '离线目录内未找到漫画图片';
      });
      _scheduleProgress();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '读取离线话目录失败：$e';
      });
    }
  }

  Future<void> _loadEpisode(int index, {List<Uri>? initialPages}) async {
    if (index < 0 || index >= _episodes.length) return;
    final token = ++_loadToken;
    final oldController = _pageController;
    setState(() {
      _episodeIndex = index;
      _loading = true;
      _error = null;
      _currentPage = 0;
      _networkPages = const [];
      _pageController = PageController();
    });
    WidgetsBinding.instance
        .addPostFrameCallback((_) => oldController?.dispose());

    try {
      var pages = initialPages ?? const <Uri>[];
      if (pages.isEmpty) {
        final resolver = _resolver;
        if (resolver == null) {
          throw StateError('当前源未提供在线章节解析回调');
        }
        final resource = await resolver(_episodes[index]);
        if (!mounted || token != _loadToken) return;
        if (resource is! ComicPages) {
          throw StateError('该章节不是漫画内容');
        }
        pages = resource.images;
        _headers = {..._headers, ...resource.headers};
      }
      if (!mounted) return;
      if (token != _loadToken) return;
      setState(() {
        _networkPages = pages;
        _loading = false;
      });
      _scheduleProgress();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _precacheAround(0);
      });
    } catch (e) {
      if (!mounted || token != _loadToken) return;
      setState(() {
        _loading = false;
        _error = '加载本话失败：$e';
      });
    }
  }

  Future<void> _goEpisode(int index) async {
    if (index < 0 || index >= _episodes.length || _loading) return;
    await _loadEpisode(index);
  }

  // ------------------------------------------------------------ 图片渲染

  Widget _buildPageImage(int index, {required BoxFit fit}) {
    if (_memoryPages.isNotEmpty) {
      if (index < 0 || index >= _memoryPages.length) {
        return const SizedBox.shrink();
      }
      return Image.memory(
        _memoryPages[index],
        fit: fit,
        gaplessPlayback: true,
      );
    }
    if (_filePages.isNotEmpty) {
      if (index < 0 || index >= _filePages.length) {
        return const SizedBox.shrink();
      }
      return Image.file(
        _filePages[index],
        fit: fit,
        gaplessPlayback: true,
      );
    }
    if (index < 0 || index >= _networkPages.length) {
      return const SizedBox.shrink();
    }
    return CachedNetworkImage(
      imageUrl: _networkPages[index].toString(),
      httpHeaders: _headers,
      fit: fit,
      fadeInDuration: const Duration(milliseconds: 120),
      placeholder: (_, __) => const Center(
        child: SizedBox(
          width: 22,
          height: 22,
          child: CircularProgressIndicator(strokeWidth: 1.8),
        ),
      ),
      errorWidget: (_, __, ___) => const Center(
        child: Icon(
          CupertinoIcons.exclamationmark_triangle,
          color: OmniTheme.textTertiary,
          size: 30,
        ),
      ),
    );
  }

  void _precacheAround(int page) {
    if (_networkPages.isEmpty) return;
    for (var i = page + 1; i <= page + 3 && i < _networkPages.length; i++) {
      final provider = CachedNetworkImageProvider(
        _networkPages[i].toString(),
        headers: _headers,
      );
      unawaited(
        precacheImage(provider, context).catchError((Object _) {}),
      );
    }
  }

  // ------------------------------------------------------------ 进度

  void _onWebtoonScroll() {
    _scheduleProgress();
  }

  void _scheduleProgress() {
    _progressTimer?.cancel();
    _progressTimer = Timer(const Duration(milliseconds: 450), _persistProgress);
  }

  Future<void> _persistProgress() async {
    try {
      final scrollOffset = (_webtoonController?.hasClients ?? false)
          ? (_webtoonController!.offset)
          : 0.0;
      await OmniDatabase.instance.upsertProgress(
        MediaProgress(
          workId: _progressWorkId,
          episodeIndex: _episodeIndex,
          episodeLabel: _episodeTitle,
          pageIndex: _currentPage,
          scrollOffset: scrollOffset,
          updatedAtMs: DateTime.now().millisecondsSinceEpoch,
        ),
      );
    } catch (_) {
      // 作品尚未入库时外键约束会拒绝写入，阅读行为不受影响
    }
  }

  // ------------------------------------------------------------ 模式

  void _cycleMode() {
    final next = switch (_mode) {
      _modeWebtoon => _modeSingle,
      _modeSingle => _modeDouble,
      _ => _modeWebtoon,
    };
    _setMode(next);
  }

  void _setMode(String mode) {
    if (mode == _mode) return;
    final old = _pageController;
    final initialPage = switch (mode) {
      _modeSingle =>
        _currentPage.clamp(0, _pageCount == 0 ? 0 : _pageCount - 1).toInt(),
      _modeDouble => _spreadForPage(_currentPage),
      _ => 0,
    };
    setState(() {
      _mode = mode;
      _pageController = PageController(initialPage: initialPage);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => old?.dispose());
    if (mode != _modeWebtoon) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _precacheAround(_currentPage);
      });
    }
  }

  String get _modeLabel => switch (_mode) {
        _modeSingle => '单页右翻',
        _modeDouble => '双页对开',
        _ => '条漫模式',
      };

  IconData get _modeIcon => switch (_mode) {
        _modeSingle => Icons.crop_portrait,
        _modeDouble => Icons.auto_stories,
        _ => Icons.view_stream_outlined,
      };

  int get _spreadCount {
    final count = _pageCount;
    if (count <= 1) return count;
    return 1 + ((count - 1) / 2).ceil();
  }

  int _spreadForPage(int page) {
    if (page <= 0) return 0;
    return 1 + (page - 1) ~/ 2;
  }

  List<int> _pagesForSpread(int spread) {
    final count = _pageCount;
    if (count == 0) return const [];
    if (spread <= 0) return const [0];
    final first = spread * 2 - 1;
    final second = first + 1;
    return [
      if (first < count) first,
      if (second < count) second,
    ];
  }

  // ------------------------------------------------------------ 目录 / 缓存

  void _openToc() {
    if (_episodes.isEmpty) return;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xF20D0F14),
      builder: (ctx) => SafeArea(
        child: ListView.builder(
          itemCount: _episodes.length,
          itemBuilder: (_, i) {
            final active = i == _episodeIndex;
            return ListTile(
              dense: true,
              title: Text(
                _episodes[i].title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: active ? OmniTheme.accentCyan : Colors.white,
                  fontWeight: active ? FontWeight.w700 : FontWeight.normal,
                ),
              ),
              trailing: active
                  ? const Icon(
                      CupertinoIcons.play_fill,
                      size: 14,
                      color: OmniTheme.accentCyan,
                    )
                  : null,
              onTap: () {
                Navigator.pop(ctx);
                _goEpisode(i);
              },
            );
          },
        ),
      ),
    );
  }

  Future<void> _cacheCurrentChapter() async {
    if (_caching) return;
    if (_networkPages.isEmpty) {
      _toast('当前话已可离线阅读，无需重复缓存');
      return;
    }
    final pages = List<Uri>.of(_networkPages);
    final recordId = 'comic_${_safeId(_progressWorkId)}_$_episodeIndex';
    final now = DateTime.now().millisecondsSinceEpoch;

    setState(() {
      _caching = true;
      _cacheProgress = 0;
    });

    Directory? chapterDir;
    var completed = 0;
    DownloadRecord record = DownloadRecord(
      id: recordId,
      workId: _progressWorkId,
      channel: MediaChannel.comic,
      title: widget.title,
      episodeLabel: _episodeTitle,
      status: 'downloading',
      totalUnits: pages.length,
      completedUnits: 0,
      localPath: '',
      createdAtMs: now,
    );

    try {
      final support = await getApplicationSupportDirectory();
      final root = Directory(
        p.join(support.path, 'downloads', 'comic_${_safeId(_progressWorkId)}'),
      );
      chapterDir = Directory(p.join(root.path, '${_episodeIndex + 1}'));
      if (await chapterDir.exists()) {
        await chapterDir.delete(recursive: true);
      }
      await chapterDir.create(recursive: true);
      record = record.copyWith(localPath: chapterDir.path);
      await OmniDatabase.instance.upsertDownload(record);

      for (var start = 0; start < pages.length; start += 4) {
        final end = start + 4 < pages.length ? start + 4 : pages.length;
        await Future.wait([
          for (var i = start; i < end; i++)
            _downloadPage(pages[i], chapterDir, i),
        ]);
        completed = end;
        record = record.copyWith(completedUnits: completed);
        await OmniDatabase.instance.upsertDownload(record);
        if (mounted) {
          setState(() => _cacheProgress = completed / pages.length);
        }
      }

      record = record.copyWith(
        status: 'completed',
        completedUnits: pages.length,
      );
      await OmniDatabase.instance.upsertDownload(record);
      if (!mounted) return;
      _toast('本话已缓存到本地，可在「离线缓存」中直接打开');
    } catch (e) {
      try {
        record = record.copyWith(
          status: 'failed',
          completedUnits: completed,
          errorMessage: e.toString(),
        );
        await OmniDatabase.instance.upsertDownload(record);
      } catch (_) {}
      if (mounted) _toast('缓存失败：$e');
    } finally {
      if (mounted) {
        setState(() {
          _caching = false;
          _cacheProgress = 0;
        });
      }
    }
  }

  Future<void> _downloadPage(Uri uri, Directory dir, int index) async {
    final ext = _extensionOf(uri);
    final name = '${(index + 1).toString().padLeft(4, '0')}$ext';
    final file = File(p.join(dir.path, name));
    await _dio.download(
      uri.toString(),
      file.path,
      options: Options(headers: _headers),
    );
  }

  String _extensionOf(Uri uri) {
    final last = uri.path.split('/').last;
    final dot = last.lastIndexOf('.');
    if (dot >= 0) {
      final ext = last.substring(dot).toLowerCase();
      if (const ['.jpg', '.jpeg', '.png', '.webp', '.gif'].contains(ext)) {
        return ext;
      }
    }
    return '.jpg';
  }

  // ------------------------------------------------------------ 换源

  Future<void> _openSourceSwitch() async {
    final configs = ref.read(sourcesProvider).valueOrNull ?? const [];
    if (configs.isEmpty) {
      _toast('尚未安装可用的书漫源');
      return;
    }
    final selection = await showModalBottomSheet<SourceSwitchSelection>(
      context: context,
      backgroundColor: const Color(0xF20D0F14),
      isScrollControlled: true,
      builder: (_) => SourceSwitchSheet(
        keyword: widget.title,
        channel: MediaChannel.comic,
        configs: configs,
      ),
    );
    if (selection == null || !mounted) return;

    final adapter = SourceRegistry.buildAdapter(selection.config);
    if (adapter == null) {
      _toast('该源配置无法启用');
      return;
    }
    setState(() => _loading = true);
    try {
      final detail = await adapter.detail(selection.hit);
      final chapters = detail.roads.values.expand((list) => list).toList();
      if (chapters.isEmpty) {
        throw StateError('该源未返回目录');
      }
      final target = _matchEpisodeIndex(chapters);
      setState(() {
        _episodes = chapters;
        _resolver = adapter.resolve;
        _headers = const {};
      });
      await _loadEpisode(target);
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      _toast('换源失败：$e');
    }
  }

  int _matchEpisodeIndex(List<EpisodeRef> chapters) {
    if (chapters.isEmpty) return 0;
    final current = (_episodes.isNotEmpty && _episodeIndex < _episodes.length)
        ? _episodes[_episodeIndex].title
        : '';
    final currentNumber = _chapterNumber(current);
    if (currentNumber != null) {
      for (var i = 0; i < chapters.length; i++) {
        if (_chapterNumber(chapters[i].title) == currentNumber) return i;
      }
    }
    final normalized = _normalizeTitle(current);
    if (normalized.isNotEmpty) {
      for (var i = 0; i < chapters.length; i++) {
        final candidate = _normalizeTitle(chapters[i].title);
        if (candidate == normalized ||
            candidate.contains(normalized) ||
            normalized.contains(candidate)) {
          return i;
        }
      }
    }
    return _episodeIndex.clamp(0, chapters.length - 1).toInt();
  }

  String? _chapterNumber(String title) {
    final match = RegExp(
      r'第\s*([0-9]+(?:\.[0-9]+)?)\s*[话話章节回集]',
    ).firstMatch(title);
    if (match != null) return match.group(1);
    final bare = RegExp(r'^\s*([0-9]+(?:\.[0-9]+)?)\s*$').firstMatch(title);
    return bare?.group(1);
  }

  String _normalizeTitle(String title) {
    return title
        .toLowerCase()
        .replaceAll(RegExp(r'[\s\-_·:：,，.。!！?？()（）\[\]【】]+'), '');
  }

  String _safeId(String raw) {
    final slug = raw
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9\u4e00-\u9fa5]+'), '_')
        .replaceAll(RegExp('_+'), '_')
        .replaceAll(RegExp(r'^_|_$'), '');
    return slug.isEmpty ? raw.hashCode.abs().toString() : slug;
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  // ------------------------------------------------------------ 构建

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black.withValues(alpha: 0.88),
        foregroundColor: Colors.white,
        title: Text(
          _hasEpisodes ? '${widget.title} · $_episodeTitle' : widget.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700),
        ),
        actions: [
          if (_hasEpisodes)
            IconButton(
              tooltip: '章节目录',
              onPressed: _openToc,
              icon: const Icon(Icons.list_rounded, size: 21),
            ),
          IconButton(
            tooltip: '切换阅读模式（$_modeLabel）',
            onPressed: _pageCount == 0 ? null : _cycleMode,
            icon: Icon(_modeIcon, size: 21),
          ),
          if (_hasEpisodes)
            IconButton(
              tooltip: _caching
                  ? '缓存中 ${(_cacheProgress * 100).toStringAsFixed(0)}%'
                  : '缓存本话',
              onPressed: _caching ? null : _cacheCurrentChapter,
              icon: _caching
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 1.7),
                    )
                  : const Icon(Icons.download_outlined, size: 21),
            ),
          if (_hasEpisodes)
            IconButton(
              tooltip: '换源',
              onPressed: _openSourceSwitch,
              icon: const Icon(Icons.swap_horiz_rounded, size: 22),
            ),
        ],
      ),
      body: Column(
        children: [
          Expanded(child: _buildBody()),
          _buildBottomBar(),
        ],
      ),
    );
  }

  Widget _buildBody() {
    if (_loading) {
      return const Center(child: CupertinoActivityIndicator(radius: 13));
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                CupertinoIcons.exclamationmark_triangle,
                size: 36,
                color: OmniTheme.textTertiary,
              ),
              const SizedBox(height: 12),
              Text(
                _error!,
                textAlign: TextAlign.center,
                style: const TextStyle(color: OmniTheme.textSecondary),
              ),
              if (_hasEpisodes) ...[
                const SizedBox(height: 16),
                OutlinedButton(
                  onPressed: () => _loadEpisode(_episodeIndex),
                  child: const Text('重试'),
                ),
              ],
            ],
          ),
        ),
      );
    }
    if (_pageCount == 0) {
      return const Center(
        child: Text(
          '本话没有可显示的图片',
          style: TextStyle(color: OmniTheme.textSecondary),
        ),
      );
    }

    return switch (_mode) {
      _modeSingle => _buildSinglePage(),
      _modeDouble => _buildDoublePage(),
      _ => _buildWebtoon(),
    };
  }

  Widget _buildWebtoon() {
    return ListView.builder(
      controller: _webtoonController,
      physics: OmniTheme.iosScrollPhysics,
      itemCount: _pageCount,
      itemBuilder: (_, index) => _buildPageImage(index, fit: BoxFit.fitWidth),
    );
  }

  Widget _buildSinglePage() {
    return PageView.builder(
      controller: _pageController,
      reverse: true, // 日漫右→左翻页
      physics: OmniTheme.iosScrollPhysics,
      itemCount: _pageCount,
      onPageChanged: (index) {
        setState(() => _currentPage = index);
        _scheduleProgress();
        _precacheAround(index);
      },
      itemBuilder: (_, index) => InteractiveViewer(
        minScale: 1.0,
        maxScale: 4.0,
        child: Center(child: _buildPageImage(index, fit: BoxFit.contain)),
      ),
    );
  }

  Widget _buildDoublePage() {
    return PageView.builder(
      controller: _pageController,
      reverse: true,
      physics: OmniTheme.iosScrollPhysics,
      itemCount: _spreadCount,
      onPageChanged: (spread) {
        final pages = _pagesForSpread(spread);
        if (pages.isEmpty) return;
        setState(() => _currentPage = pages.first);
        _scheduleProgress();
        _precacheAround(pages.first);
      },
      itemBuilder: (_, spread) {
        final pages = _pagesForSpread(spread);
        if (pages.isEmpty) return const SizedBox.shrink();
        if (pages.length == 1) {
          return InteractiveViewer(
            minScale: 1.0,
            maxScale: 4.0,
            child: Center(
              child: _buildPageImage(pages.first, fit: BoxFit.contain),
            ),
          );
        }
        // 右→左阅读：较早的一页显示在右侧
        final left = pages.last;
        final right = pages.first;
        return Row(
          children: [
            Expanded(
              child: InteractiveViewer(
                minScale: 1.0,
                maxScale: 4.0,
                child:
                    Center(child: _buildPageImage(left, fit: BoxFit.contain)),
              ),
            ),
            Expanded(
              child: InteractiveViewer(
                minScale: 1.0,
                maxScale: 4.0,
                child: Center(
                  child: _buildPageImage(right, fit: BoxFit.contain),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildBottomBar() {
    final pages = _pageCount;
    final label = _mode == _modeDouble
        ? _doublePageLabel(pages)
        : (pages == 0 ? '0 / 0' : '${_currentPage + 1} / $pages');
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xF20A0C12),
        border: Border(
          top: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
        ),
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 52,
          child: Row(
            children: [
              IconButton(
                tooltip: '上一话',
                onPressed: _hasEpisodes && _episodeIndex > 0
                    ? () => _goEpisode(_episodeIndex - 1)
                    : null,
                icon: const Icon(Icons.skip_previous_rounded),
              ),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      _modeLabel,
                      style: const TextStyle(
                        fontSize: 11,
                        color: OmniTheme.accentCyan,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      label,
                      style: const TextStyle(
                        fontSize: 12,
                        color: OmniTheme.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: '下一话',
                onPressed: _hasEpisodes && _episodeIndex < _episodes.length - 1
                    ? () => _goEpisode(_episodeIndex + 1)
                    : null,
                icon: const Icon(Icons.skip_next_rounded),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _doublePageLabel(int pages) {
    if (pages == 0) return '0 / 0';
    final spreadPages = _pagesForSpread(_spreadForPage(_currentPage));
    if (spreadPages.isEmpty) return '${_currentPage + 1} / $pages';
    if (spreadPages.length == 1) {
      return '${spreadPages.first + 1} / $pages';
    }
    return '${spreadPages.first + 1}-${spreadPages.last + 1} / $pages';
  }
}
