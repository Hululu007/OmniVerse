import 'dart:io';
import 'dart:typed_data';
import 'package:archive/archive.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import '../../core/theme/omni_theme.dart';
import '../../core/widgets/glass_components.dart';

/// 本地漫画阅读器（支持 .cbz / .zip 压缩包，条漫瀑布流 / 日漫右→左翻页 一键切换）
class ComicReaderPage extends StatefulWidget {
  final String title;
  final String archivePath;

  const ComicReaderPage({
    super.key,
    required this.title,
    required this.archivePath,
  });

  @override
  State<ComicReaderPage> createState() => _ComicReaderPageState();
}

class _ComicReaderPageState extends State<ComicReaderPage> {
  final List<Uint8List> _pages = [];
  bool _loading = true;
  String? _error;
  bool _webtoonMode = true; // true=条漫上下无缝瀑布流，false=日漫右→左翻页
  int _currentPage = 0;

  @override
  void initState() {
    super.initState();
    _loadArchive();
  }

  Future<void> _loadArchive() async {
    try {
      final bytes = await File(widget.archivePath).readAsBytes();
      final archive = ZipDecoder().decodeBytes(bytes);
      final imageFiles = archive.files.where((f) {
        if (!f.isFile) return false;
        final lower = f.name.toLowerCase();
        return lower.endsWith('.jpg') ||
            lower.endsWith('.jpeg') ||
            lower.endsWith('.png') ||
            lower.endsWith('.webp');
      }).toList()
        ..sort((a, b) => a.name.compareTo(b.name));

      for (final f in imageFiles) {
        final content = f.content;
        if (content is List<int>) {
          _pages.add(Uint8List.fromList(content));
        }
      }
      if (mounted) {
        setState(() {
          _loading = false;
          if (_pages.isEmpty) _error = '压缩包内未找到 JPG/PNG/WEBP 漫画图片';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = '读取漫画包失败：$e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black.withValues(alpha: 0.78),
        title: Text(
          '${widget.title} (${_pages.isEmpty ? 0 : _currentPage + 1}/${_pages.length})',
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: GlassPressable(
              onTap: () => setState(() => _webtoonMode = !_webtoonMode),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Text(
                  _webtoonMode ? '条漫模式' : '日漫右翻',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: OmniTheme.accentCyan,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CupertinoActivityIndicator())
          : _error != null
              ? Center(
                  child: Text(
                    _error!,
                    style: const TextStyle(color: OmniTheme.textSecondary),
                  ),
                )
              : _webtoonMode
                  ? ListView.builder(
                      physics: OmniTheme.iosScrollPhysics,
                      itemCount: _pages.length,
                      itemBuilder: (_, idx) => Image.memory(
                        _pages[idx],
                        fit: BoxFit.fitWidth,
                        gaplessPlayback: true,
                      ),
                    )
                  : PageView.builder(
                      reverse: true, // 日漫右→左翻页
                      physics: OmniTheme.iosScrollPhysics,
                      itemCount: _pages.length,
                      onPageChanged: (i) => setState(() => _currentPage = i),
                      itemBuilder: (_, idx) => InteractiveViewer(
                        minScale: 1.0,
                        maxScale: 3.5,
                        child: Center(
                          child: Image.memory(
                            _pages[idx],
                            fit: BoxFit.contain,
                            gaplessPlayback: true,
                          ),
                        ),
                      ),
                    ),
    );
  }
}
