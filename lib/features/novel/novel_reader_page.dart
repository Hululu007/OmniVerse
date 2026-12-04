import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../core/models/media_channel.dart';
import '../../core/models/progress.dart';
import '../../core/models/source_config.dart';
import '../../core/providers/app_providers.dart';
import '../../core/readers/epub_parser.dart';
import '../../core/sources/source_adapter.dart';
import '../../core/sources/source_registry.dart';
import '../../core/storage/omni_database.dart';
import '../../core/theme/omni_theme.dart';
import '../readers/source_switch_sheet.dart';

/// 沉浸式小说阅读器：
/// - 本地 `.txt` / `.md` / `.epub` 与在线多章模式
/// - 上下滚动 / 左右分页双模式，保留护眼 3 套配色与字号调节
/// - 自动预载下一章、断点记忆、章节缓存与一键换源
class NovelReaderPage extends ConsumerStatefulWidget {
  final String title;
  final String? filePath;
  final String? workId;
  final String? sourceId;
  final List<EpisodeRef> episodes;
  final int initialEpisodeIndex;
  final Future<PlayableResource> Function(EpisodeRef)? onResolveEpisode;
  final NovelChapter? initialChapter;

  const NovelReaderPage({
    super.key,
    required this.title,
    this.filePath,
    this.workId,
    this.sourceId,
    this.episodes = const [],
    this.initialEpisodeIndex = 0,
    this.onResolveEpisode,
    this.initialChapter,
  });

  @override
  ConsumerState<NovelReaderPage> createState() => _NovelReaderPageState();
}

class _NovelReaderPageState extends ConsumerState<NovelReaderPage> {
  final List<NovelChapter> _localChapters = [];
  final Map<int, NovelChapter> _remoteChapters = {};
  final Set<int> _preloading = {};

  late List<EpisodeRef> _episodes;
  late int _chapterIndex;
  Future<PlayableResource> Function(EpisodeRef)? _resolver;

  double _fontSize = 18.0;
  String _themeMode = 'dark'; // dark | sepia | green
  bool _paged = false;
  bool _loading = true;
  bool _caching = false;
  bool _switchingChapter = false;
  String? _error;
  String _bookTitle = '';
  String _author = '';

  PageController? _pageController;
  ScrollController? _scrollController;
  Timer? _progressTimer;
  Timer? _switchTimer;
  int _sourceGeneration = 0;
  int _loadToken = 0;

  int _pageIndex = 0;
  List<String> _pages = const [];
  String? _pagesKey;

  @override
  void initState() {
    super.initState();
    _episodes = List<EpisodeRef>.of(widget.episodes);
    _chapterIndex = widget.initialEpisodeIndex
        .clamp(0, _episodes.isEmpty ? 0 : _episodes.length - 1)
        .toInt();
    _resolver = widget.onResolveEpisode;
    _bookTitle = widget.title;
    _pageController = PageController();
    _scrollController = ScrollController()..addListener(_scheduleProgress);

    final filePath = widget.filePath;
    if (filePath != null && filePath.isNotEmpty) {
      _loadLocalFile(filePath);
      return;
    }
    if (_episodes.isNotEmpty) {
      final initial = widget.initialChapter;
      if (initial != null) {
        _remoteChapters[_chapterIndex] = initial;
        _loading = false;
        _afterChapterLoaded();
      } else {
        _loadRemoteChapter(_chapterIndex);
      }
      return;
    }
    _loading = false;
    _error = '未提供可阅读的书籍内容';
  }

  @override
  void dispose() {
    _progressTimer?.cancel();
    _switchTimer?.cancel();
    _pageController?.dispose();
    _scrollController
      ?..removeListener(_scheduleProgress)
      ..dispose();
    super.dispose();
  }

  // ------------------------------------------------------------ 载入本地书

  Future<void> _loadLocalFile(String path) async {
    try {
      final lower = path.toLowerCase();
      final chapters = <NovelChapter>[];
      var title = widget.title;
      var author = '';
      if (lower.endsWith('.epub')) {
        final bytes = await File(path).readAsBytes();
        final book = EpubParser.parseBytes(bytes);
        if (book.title.trim().isNotEmpty) title = book.title.trim();
        author = book.author.trim();
        for (final chapter in book.chapters) {
          chapters.add(
            NovelChapter(title: chapter.title, content: chapter.content),
          );
        }
      } else {
        final raw = await File(path).readAsString();
        chapters.addAll(_splitChapters(raw));
      }

      if (!mounted) return;
      setState(() {
        _localChapters
          ..clear()
          ..addAll(chapters);
        _bookTitle = title;
        _author = author;
        _chapterIndex = 0;
        _loading = false;
        _error = chapters.isEmpty ? '文件中没有可阅读的章节内容' : null;
        _pageIndex = 0;
        _pages = const [];
        _pagesKey = null;
      });
      _afterChapterLoaded();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '读取本地书籍失败（请确认文件编码为 UTF-8）：$e';
      });
    }
  }

  List<NovelChapter> _splitChapters(String text) {
    final chapterRegex = RegExp(
      r'^(第[零一二三四五六七八九十百千万0-9]+[章节回卷集].*|#+\s+.+)$',
      multiLine: true,
    );
    final matches = chapterRegex.allMatches(text).toList();
    if (matches.isEmpty) {
      return [NovelChapter(title: widget.title, content: text.trim())];
    }

    final list = <NovelChapter>[];
    if (matches.first.start > 20) {
      list.add(
        NovelChapter(
          title: '序章',
          content: text.substring(0, matches.first.start).trim(),
        ),
      );
    }
    for (var i = 0; i < matches.length; i++) {
      final title =
          matches[i].group(0)!.replaceFirst(RegExp(r'^#+\s*'), '').trim();
      final start = matches[i].end;
      final end = i + 1 < matches.length ? matches[i + 1].start : text.length;
      list.add(
        NovelChapter(
          title: title,
          content: text.substring(start, end).trim(),
        ),
      );
    }
    return list;
  }

  // ------------------------------------------------------------ 在线章节

  Future<void> _loadRemoteChapter(int index, {bool jumpToEnd = false}) async {
    if (index < 0 || index >= _episodes.length) return;
    final token = ++_loadToken;
    final cached = _remoteChapters[index];
    if (cached != null) {
      final old = _pageController;
      setState(() {
        _chapterIndex = index;
        _loading = false;
        _error = null;
        _pageIndex = 0;
        _pages = const [];
        _pagesKey = null;
        _pageController = PageController();
      });
      WidgetsBinding.instance.addPostFrameCallback((_) => old?.dispose());
      _afterChapterLoaded(jumpToEnd: jumpToEnd);
      return;
    }

    final old = _pageController;
    setState(() {
      _chapterIndex = index;
      _loading = true;
      _error = null;
      _pageIndex = 0;
      _pages = const [];
      _pagesKey = null;
      _pageController = PageController();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => old?.dispose());

    try {
      final resolver = _resolver;
      if (resolver == null) {
        throw StateError('当前源未提供在线章节解析回调');
      }
      final generation = _sourceGeneration;
      final resource = await resolver(_episodes[index]);
      if (!mounted || token != _loadToken || generation != _sourceGeneration) {
        return;
      }
      if (resource is! NovelChapter) {
        throw StateError('该章节不是小说正文');
      }
      _remoteChapters[index] = resource;
      setState(() => _loading = false);
      _afterChapterLoaded(jumpToEnd: jumpToEnd);
    } catch (e) {
      if (!mounted || token != _loadToken) return;
      setState(() {
        _loading = false;
        _error = '加载章节失败：$e';
      });
    }
  }

  void _afterChapterLoaded({bool jumpToEnd = false}) {
    _scheduleProgress();
    _preloadNext();
    if (jumpToEnd && _paged) {
      Future<void>.delayed(const Duration(milliseconds: 120), () {
        if (!mounted) return;
        final total = _pages.length;
        if (total == 0) return;
        _pageController?.jumpToPage(total - 1);
        setState(() => _pageIndex = total - 1);
      });
    }
  }

  void _preloadNext() {
    if (_localChapters.isNotEmpty) return;
    final realResolver = _resolver;
    if (realResolver == null) return;
    final next = _chapterIndex + 1;
    if (next < 0 || next >= _episodes.length) return;
    if (_remoteChapters.containsKey(next) || _preloading.contains(next)) return;
    _preloadRemote(next);
  }

  Future<void> _preloadRemote(int index) async {
    final resolver = _resolver;
    if (resolver == null) return;
    _preloading.add(index);
    final generation = _sourceGeneration;
    try {
      final resource = await resolver(_episodes[index]);
      if (generation != _sourceGeneration) return;
      if (resource is NovelChapter) {
        _remoteChapters[index] = resource;
      }
    } catch (_) {
      // 预载失败不打扰当前阅读，用户切章时会再次尝试
    } finally {
      _preloading.remove(index);
    }
  }

  // ------------------------------------------------------------ 章节导航

  int get _chapterCount {
    if (_localChapters.isNotEmpty) return _localChapters.length;
    return _episodes.length;
  }

  NovelChapter? get _currentChapter {
    if (_localChapters.isNotEmpty) {
      if (_chapterIndex < 0 || _chapterIndex >= _localChapters.length) {
        return null;
      }
      return _localChapters[_chapterIndex];
    }
    return _remoteChapters[_chapterIndex];
  }

  String _chapterTitleAt(int index) {
    if (_localChapters.isNotEmpty) {
      if (index < 0 || index >= _localChapters.length) return '';
      return _localChapters[index].title;
    }
    if (index < 0 || index >= _episodes.length) return '';
    return _episodes[index].title;
  }

  String get _currentTitle => _chapterTitleAt(_chapterIndex);

  String get _displayText {
    final chapter = _currentChapter;
    if (chapter == null) return '';
    final content = chapter.content.trim();
    final title = chapter.title.trim();
    if (content.isEmpty) return '（本章暂无可显示的文本内容）';
    if (title.isEmpty || content.startsWith(title)) return content;
    return '$title\n\n$content';
  }

  Future<void> _goToChapter(int index, {bool jumpToEnd = false}) async {
    if (index < 0 || index >= _chapterCount) return;
    if (_localChapters.isNotEmpty) {
      final old = _pageController;
      setState(() {
        _chapterIndex = index;
        _error = null;
        _loading = false;
        _pageIndex = 0;
        _pages = const [];
        _pagesKey = null;
        _pageController = PageController();
      });
      WidgetsBinding.instance.addPostFrameCallback((_) => old?.dispose());
      _afterChapterLoaded(jumpToEnd: jumpToEnd);
      return;
    }
    await _loadRemoteChapter(index, jumpToEnd: jumpToEnd);
  }

  void _switchChapter(int delta, {bool jumpToEnd = false}) {
    if (_switchingChapter) return;
    final target = _chapterIndex + delta;
    if (target < 0 || target >= _chapterCount) return;
    _switchingChapter = true;
    _switchTimer?.cancel();
    _switchTimer = Timer(const Duration(milliseconds: 700), () {
      _switchingChapter = false;
    });
    _goToChapter(target, jumpToEnd: jumpToEnd);
  }

  bool _onScrollNotification(ScrollNotification notification) {
    if (notification is OverscrollNotification) {
      if (notification.overscroll > 10) {
        _switchChapter(1);
      } else if (notification.overscroll < -10) {
        _switchChapter(-1, jumpToEnd: true);
      }
    }
    return false;
  }

  void _openToc() {
    if (_chapterCount == 0) return;
    final pal = _palette();
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xF20D0F14),
      builder: (ctx) => SafeArea(
        child: ListView.builder(
          itemCount: _chapterCount,
          itemBuilder: (_, i) {
            final active = i == _chapterIndex;
            return ListTile(
              dense: true,
              title: Text(
                _chapterTitleAt(i),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: active ? pal.accent : Colors.white,
                  fontWeight: active ? FontWeight.w700 : FontWeight.normal,
                ),
              ),
              trailing: active
                  ? Icon(
                      CupertinoIcons.play_fill,
                      size: 14,
                      color: pal.accent,
                    )
                  : null,
              onTap: () {
                Navigator.pop(ctx);
                _goToChapter(i);
              },
            );
          },
        ),
      ),
    );
  }

  // ------------------------------------------------------------ 配色 / 字号

  ({Color bg, Color fg, Color accent}) _palette() {
    return switch (_themeMode) {
      'sepia' => (
          bg: const Color(0xFFF3E9D2),
          fg: const Color(0xFF2C2318),
          accent: const Color(0xFFB4762B),
        ),
      'green' => (
          bg: const Color(0xFFDCECD8),
          fg: const Color(0xFF1E2D1E),
          accent: const Color(0xFF2E7D32),
        ),
      _ => (
          bg: const Color(0xFF000000),
          fg: const Color(0xFFE2E8F0),
          accent: OmniTheme.accentCyan,
        ),
    };
  }

  void _changeFont(double delta) {
    final old = _pageController;
    setState(() {
      _fontSize = (_fontSize + delta).clamp(14.0, 28.0).toDouble();
      _pageIndex = 0;
      _pages = const [];
      _pagesKey = null;
      _pageController = PageController();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => old?.dispose());
  }

  void _togglePaged() {
    final old = _pageController;
    setState(() {
      _paged = !_paged;
      _pageIndex = 0;
      _pages = const [];
      _pagesKey = null;
      _pageController = PageController();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => old?.dispose());
  }

  void _cycleTheme() {
    setState(() {
      _themeMode = switch (_themeMode) {
        'dark' => 'sepia',
        'sepia' => 'green',
        _ => 'dark',
      };
    });
  }

  // ------------------------------------------------------------ 进度

  String get _progressWorkId {
    final raw = widget.workId?.trim() ?? '';
    if (raw.isNotEmpty) return raw;
    return 'novel_${_safeId(_bookTitle)}';
  }

  void _scheduleProgress() {
    _progressTimer?.cancel();
    _progressTimer = Timer(const Duration(milliseconds: 450), _persistProgress);
  }

  Future<void> _persistProgress() async {
    try {
      final scrollOffset = (_scrollController?.hasClients ?? false)
          ? _scrollController!.offset
          : 0.0;
      await OmniDatabase.instance.upsertProgress(
        MediaProgress(
          workId: _progressWorkId,
          episodeIndex: _chapterIndex,
          episodeLabel: _currentTitle,
          pageIndex: _pageIndex,
          scrollOffset: scrollOffset,
          updatedAtMs: DateTime.now().millisecondsSinceEpoch,
        ),
      );
    } catch (_) {
      // 作品尚未入库时外键约束会拒绝写入，阅读行为不受影响
    }
  }

  // ------------------------------------------------------------ 缓存 / 换源

  Future<NovelChapter?> _ensureChapter(int index) async {
    final cached = _remoteChapters[index];
    if (cached != null) return cached;
    final resolver = _resolver;
    if (resolver == null) return null;
    try {
      final resource = await resolver(_episodes[index]);
      if (resource is NovelChapter) {
        _remoteChapters[index] = resource;
        return resource;
      }
    } catch (_) {}
    return null;
  }

  Future<void> _cacheChapters() async {
    if (_caching) return;
    if (_localChapters.isNotEmpty) {
      _toast('本地书籍无需缓存');
      return;
    }
    if (_episodes.isEmpty || _resolver == null) {
      _toast('当前章节不支持缓存');
      return;
    }

    setState(() => _caching = true);
    var cachedCount = 0;
    final now = DateTime.now().millisecondsSinceEpoch;
    final end = (_chapterIndex + 5).clamp(0, _episodes.length).toInt();
    try {
      final support = await getApplicationSupportDirectory();
      final dir = Directory(
        p.join(support.path, 'downloads', 'novel_${_safeId(_progressWorkId)}'),
      );
      await dir.create(recursive: true);

      for (var i = _chapterIndex; i < end; i++) {
        final chapter = await _ensureChapter(i);
        if (chapter == null) continue;
        final file = File(
          p.join(dir.path, '${(i + 1).toString().padLeft(4, '0')}.txt'),
        );
        await file.writeAsString(
          '${chapter.title}\n\n${chapter.content}',
          encoding: utf8,
        );
        await OmniDatabase.instance.upsertDownload(
          DownloadRecord(
            id: 'novel_${_safeId(_progressWorkId)}_$i',
            workId: _progressWorkId,
            channel: MediaChannel.novel,
            title: widget.title,
            episodeLabel: chapter.title,
            status: 'completed',
            totalUnits: 1,
            completedUnits: 1,
            localPath: file.path,
            createdAtMs: now,
          ),
        );
        cachedCount++;
      }
      if (!mounted) return;
      _toast(
        cachedCount == 0 ? '章节缓存失败，请稍后重试' : '已缓存 $cachedCount 章，可在「离线缓存」中离线阅读',
      );
    } catch (e) {
      if (mounted) _toast('缓存失败：$e');
    } finally {
      if (mounted) setState(() => _caching = false);
    }
  }

  Future<void> _openSourceSwitch() async {
    final configs = ref.read(sourcesProvider).valueOrNull ?? const [];
    if (configs.isEmpty) {
      _toast('尚未安装可用的小说源');
      return;
    }
    final selection = await showModalBottomSheet<SourceSwitchSelection>(
      context: context,
      backgroundColor: const Color(0xF20D0F14),
      isScrollControlled: true,
      builder: (_) => SourceSwitchSheet(
        keyword: _bookTitle,
        channel: MediaChannel.novel,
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
      final target = _matchChapterIndex(chapters);
      _sourceGeneration++;
      setState(() {
        _episodes = chapters;
        _resolver = adapter.resolve;
        _remoteChapters.clear();
      });
      await _loadRemoteChapter(target);
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      _toast('换源失败：$e');
    }
  }

  int _matchChapterIndex(List<EpisodeRef> chapters) {
    if (chapters.isEmpty) return 0;
    final current = _currentTitle;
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
    return _chapterIndex.clamp(0, chapters.length - 1).toInt();
  }

  String? _chapterNumber(String title) {
    final match =
        RegExp(r'第\s*([0-9]+(?:\.[0-9]+)?)\s*[话話章节回集]').firstMatch(title);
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

  // ------------------------------------------------------------ 分页

  /// 基于当前视口与字号把章节文本切分为可左右滑动的页块
  List<String> _paginate(String text, double width, double height) {
    final key =
        '$_chapterIndex:${text.hashCode}:${width.toStringAsFixed(1)}:${height.toStringAsFixed(1)}:$_fontSize';
    if (_pagesKey == key) return _pages;
    if (text.trim().isEmpty || width <= 0 || height <= 0) {
      _pages = [text];
      _pagesKey = key;
      return _pages;
    }

    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(fontSize: _fontSize, height: 1.8),
      ),
      textDirection: TextDirection.ltr,
    );
    painter.layout(maxWidth: width);
    final metrics = painter.computeLineMetrics();
    if (metrics.isEmpty) {
      _pages = [text];
      _pagesKey = key;
      return _pages;
    }

    final pages = <String>[];
    var pageTop = 0.0;
    var lastBottom = 0.0;
    var startOffset = 0;
    for (final line in metrics) {
      final top = line.baseline - line.ascent;
      final bottom = line.baseline + line.descent;
      if (bottom - pageTop > height && lastBottom > pageTop + 1) {
        final endPosition =
            painter.getPositionForOffset(Offset(width, lastBottom - 1));
        final end = endPosition.offset.clamp(startOffset, text.length).toInt();
        if (end > startOffset) {
          pages.add(text.substring(startOffset, end).trim());
          startOffset = end;
          pageTop = top;
        }
      }
      lastBottom = bottom;
    }
    if (startOffset < text.length) {
      pages.add(text.substring(startOffset).trim());
    }
    if (pages.isEmpty) pages.add(text);
    _pages = pages;
    _pagesKey = key;
    return _pages;
  }

  // ------------------------------------------------------------ 构建

  @override
  Widget build(BuildContext context) {
    final pal = _palette();
    final chapter = _currentChapter;
    final isOnline = _localChapters.isEmpty && _episodes.isNotEmpty;

    return Scaffold(
      backgroundColor: pal.bg,
      appBar: AppBar(
        backgroundColor: pal.bg,
        foregroundColor: pal.fg,
        title: Text(
          chapter?.title ?? _bookTitle,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w700,
            color: pal.fg,
          ),
        ),
        actions: [
          IconButton(
            tooltip: '目录',
            icon: const Icon(CupertinoIcons.list_bullet),
            onPressed: _chapterCount == 0 ? null : _openToc,
          ),
          IconButton(
            tooltip: _paged ? '切换为上下滚动' : '切换为左右翻页',
            icon: Icon(
              _paged ? Icons.swap_vert_rounded : Icons.menu_book_rounded,
            ),
            onPressed: _togglePaged,
          ),
          IconButton(
            tooltip: '切换护眼配色',
            icon: const Icon(CupertinoIcons.paintbrush),
            onPressed: _cycleTheme,
          ),
          if (isOnline)
            IconButton(
              tooltip: '缓存当前及后续章节',
              onPressed: _caching ? null : _cacheChapters,
              icon: _caching
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 1.7),
                    )
                  : const Icon(Icons.download_outlined),
            ),
          if (isOnline)
            IconButton(
              tooltip: '换源',
              onPressed: _openSourceSwitch,
              icon: const Icon(Icons.swap_horiz_rounded),
            ),
          PopupMenuButton<String>(
            tooltip: '字号',
            icon: const Icon(Icons.text_fields_rounded),
            onSelected: (value) {
              if (value == 'up') {
                _changeFont(1.5);
              } else if (value == 'down') {
                _changeFont(-1.5);
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'up', child: Text('增大字号')),
              PopupMenuItem(value: 'down', child: Text('减小字号')),
            ],
          ),
        ],
      ),
      body: _buildBody(pal, chapter),
    );
  }

  Widget _buildBody(
    ({Color bg, Color fg, Color accent}) pal,
    NovelChapter? chapter,
  ) {
    if (_loading) {
      return Center(
        child: CupertinoActivityIndicator(
          radius: 13,
          color: pal.fg,
        ),
      );
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                CupertinoIcons.exclamationmark_triangle,
                size: 36,
                color: pal.fg.withValues(alpha: 0.4),
              ),
              const SizedBox(height: 12),
              Text(
                _error!,
                textAlign: TextAlign.center,
                style: TextStyle(color: pal.fg),
              ),
              const SizedBox(height: 16),
              OutlinedButton(
                onPressed: () {
                  final path = widget.filePath;
                  if (path != null && path.isNotEmpty) {
                    _loadLocalFile(path);
                  } else if (_episodes.isNotEmpty) {
                    _loadRemoteChapter(_chapterIndex);
                  }
                },
                child: const Text('重试'),
              ),
            ],
          ),
        ),
      );
    }
    if (chapter == null) {
      return Center(
        child: Text(
          '正在等待章节内容…',
          style: TextStyle(color: pal.fg.withValues(alpha: 0.6)),
        ),
      );
    }

    return _paged ? _buildPaged(pal) : _buildScroll(pal, chapter);
  }

  Widget _buildScroll(
    ({Color bg, Color fg, Color accent}) pal,
    NovelChapter chapter,
  ) {
    return SingleChildScrollView(
      controller: _scrollController,
      physics: OmniTheme.iosScrollPhysics,
      padding: const EdgeInsets.fromLTRB(22, 12, 22, 48),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_author.isNotEmpty) ...[
            Text(
              _author,
              style: TextStyle(
                fontSize: 12,
                color: pal.fg.withValues(alpha: 0.55),
              ),
            ),
            const SizedBox(height: 10),
          ],
          Text(
            _displayText,
            style: TextStyle(
              fontSize: _fontSize,
              height: 1.8,
              color: pal.fg,
            ),
          ),
          const SizedBox(height: 36),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              OutlinedButton(
                onPressed: _chapterIndex > 0
                    ? () => _goToChapter(_chapterIndex - 1)
                    : null,
                child: const Text('上一章'),
              ),
              OutlinedButton(
                onPressed: _chapterIndex < _chapterCount - 1
                    ? () => _goToChapter(_chapterIndex + 1)
                    : null,
                child: const Text('下一章'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildPaged(({Color bg, Color fg, Color accent}) pal) {
    return LayoutBuilder(
      builder: (context, constraints) {
        const horizontal = 22.0;
        const vertical = 18.0;
        final width = constraints.maxWidth - horizontal * 2;
        final height = constraints.maxHeight - vertical * 2 - 24;
        final pages = _paginate(_displayText, width, height);
        final current =
            _pageIndex.clamp(0, pages.isEmpty ? 0 : pages.length - 1).toInt();
        if (current != _pageIndex) {
          _pageIndex = current;
        }
        return NotificationListener<ScrollNotification>(
          onNotification: _onScrollNotification,
          child: Stack(
            children: [
              PageView.builder(
                controller: _pageController,
                physics: OmniTheme.iosScrollPhysics,
                itemCount: pages.length,
                onPageChanged: (index) {
                  setState(() => _pageIndex = index);
                  _scheduleProgress();
                },
                itemBuilder: (_, index) => Padding(
                  padding: const EdgeInsets.fromLTRB(
                    horizontal,
                    vertical,
                    horizontal,
                    vertical + 18,
                  ),
                  child: Text(
                    pages[index],
                    style: TextStyle(
                      fontSize: _fontSize,
                      height: 1.8,
                      color: pal.fg,
                    ),
                  ),
                ),
              ),
              Positioned(
                right: 18,
                bottom: 8,
                child: Text(
                  '${current + 1} / ${pages.length}',
                  style: TextStyle(
                    fontSize: 11,
                    color: pal.fg.withValues(alpha: 0.45),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
