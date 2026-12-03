import 'dart:io';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import '../../core/theme/omni_theme.dart';

class _NovelChapter {
  final String title;
  final String body;
  const _NovelChapter(this.title, this.body);
}

/// 沉浸式护眼小说阅读器（支持本地 .txt / .md 自动按章拆目录、3 套配色、字号调节）
class NovelReaderPage extends StatefulWidget {
  final String title;
  final String filePath;

  const NovelReaderPage({
    super.key,
    required this.title,
    required this.filePath,
  });

  @override
  State<NovelReaderPage> createState() => _NovelReaderPageState();
}

class _NovelReaderPageState extends State<NovelReaderPage> {
  final List<_NovelChapter> _chapters = [];
  int _chapterIndex = 0;
  double _fontSize = 18.0;
  String _themeMode = 'dark'; // dark | sepia | green
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadTextFile();
  }

  Future<void> _loadTextFile() async {
    try {
      final raw = await File(widget.filePath).readAsString();
      final split = _splitChapters(raw);
      if (mounted) {
        setState(() {
          _chapters.addAll(split);
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = '读取文本失败（请确认文件为 UTF-8 编码）：$e';
        });
      }
    }
  }

  List<_NovelChapter> _splitChapters(String text) {
    final chapterRegex = RegExp(
      r'^(第[零一二三四五六七八九十百千万0-9]+[章节回卷集].*|#+\s+.+)$',
      multiLine: true,
    );
    final matches = chapterRegex.allMatches(text).toList();
    if (matches.isEmpty) {
      return [_NovelChapter(widget.title, text.trim())];
    }

    final list = <_NovelChapter>[];
    if (matches.first.start > 20) {
      list.add(
        _NovelChapter('序章', text.substring(0, matches.first.start).trim()),
      );
    }
    for (var i = 0; i < matches.length; i++) {
      final title = matches[i].group(0)!.replaceFirst(RegExp(r'^#+\s*'), '').trim();
      final start = matches[i].end;
      final end = i + 1 < matches.length ? matches[i + 1].start : text.length;
      list.add(_NovelChapter(title, text.substring(start, end).trim()));
    }
    return list;
  }

  ({Color bg, Color fg}) _palette() {
    return switch (_themeMode) {
      'sepia' => (bg: const Color(0xFFF3E9D2), fg: const Color(0xFF2C2318)),
      'green' => (bg: const Color(0xFFDCECD8), fg: const Color(0xFF1E2D1E)),
      _ => (bg: const Color(0xFF000000), fg: const Color(0xFFE2E8F0)),
    };
  }

  void _openToc() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xEE11141E),
      builder: (ctx) => ListView.builder(
        itemCount: _chapters.length,
        itemBuilder: (_, i) => ListTile(
          title: Text(
            _chapters[i].title,
            style: TextStyle(
              color: i == _chapterIndex ? OmniTheme.accentCyan : Colors.white,
              fontWeight:
                  i == _chapterIndex ? FontWeight.w700 : FontWeight.normal,
            ),
          ),
          onTap: () {
            Navigator.pop(ctx);
            setState(() => _chapterIndex = i);
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pal = _palette();
    final cur = _chapters.isNotEmpty ? _chapters[_chapterIndex] : null;

    return Scaffold(
      backgroundColor: pal.bg,
      appBar: AppBar(
        backgroundColor: pal.bg,
        foregroundColor: pal.fg,
        title: Text(
          cur?.title ?? widget.title,
          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: pal.fg),
        ),
        actions: [
          IconButton(
            tooltip: '目录',
            icon: const Icon(CupertinoIcons.list_bullet),
            onPressed: _chapters.isEmpty ? null : _openToc,
          ),
          IconButton(
            tooltip: '减小字号',
            icon: const Icon(CupertinoIcons.textformat_size),
            onPressed: () => setState(() => _fontSize = (_fontSize - 1.5).clamp(14, 28)),
          ),
          IconButton(
            tooltip: '增大字号',
            icon: const Icon(CupertinoIcons.plus_circle),
            onPressed: () => setState(() => _fontSize = (_fontSize + 1.5).clamp(14, 28)),
          ),
          IconButton(
            tooltip: '切换护眼配色',
            icon: const Icon(CupertinoIcons.paintbrush),
            onPressed: () => setState(() {
              _themeMode = switch (_themeMode) {
                'dark' => 'sepia',
                'sepia' => 'green',
                _ => 'dark',
              };
            }),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CupertinoActivityIndicator())
          : _error != null
              ? Center(child: Text(_error!, style: TextStyle(color: pal.fg)))
              : SingleChildScrollView(
                  physics: OmniTheme.iosScrollPhysics,
                  padding: const EdgeInsets.fromLTRB(22, 12, 22, 48),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        cur!.body,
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
                                ? () => setState(() => _chapterIndex--)
                                : null,
                            child: const Text('上一章'),
                          ),
                          OutlinedButton(
                            onPressed: _chapterIndex < _chapters.length - 1
                                ? () => setState(() => _chapterIndex++)
                                : null,
                            child: const Text('下一章'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
    );
  }
}
