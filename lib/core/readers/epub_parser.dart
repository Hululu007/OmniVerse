import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:html/dom.dart';
import 'package:html/parser.dart' as html_parser;

import 'html_readable_text.dart';

/// EPUB 结构损坏 / 非 EPUB 压缩包异常
class EpubFormatException implements Exception {
  final String message;

  const EpubFormatException(this.message);

  @override
  String toString() => message;
}

/// EPUB 单章数据
class EpubChapter {
  final String title;
  final String content;

  /// 章节内嵌插图的 EPUB 内部路径（相对压缩包根目录）
  final List<String> images;
  final String href;

  const EpubChapter({
    required this.title,
    required this.content,
    this.images = const [],
    this.href = '',
  });
}

/// EPUB 整书数据
class EpubBook {
  final String title;
  final String author;
  final List<EpubChapter> chapters;

  const EpubBook({
    required this.title,
    required this.author,
    required this.chapters,
  });
}

/// 纯 Dart EPUB 解析器（仅依赖 archive + html，零原生插件）
///
/// 支持 EPUB2（toc.ncx）与 EPUB3（nav.xhtml）目录、相对路径 manifest、
/// 章节正文清洗与插图路径提取；所有逻辑均可通过 [parseBytes] 在内存中单测。
class EpubParser {
  const EpubParser._();

  static EpubBook parseBytes(Uint8List bytes) {
    try {
      return _parseBytes(bytes);
    } on EpubFormatException {
      rethrow;
    } catch (e) {
      throw EpubFormatException('EPUB 解析失败：$e');
    }
  }

  static EpubBook _parseBytes(Uint8List bytes) {
    if (bytes.isEmpty) {
      throw const EpubFormatException('EPUB 文件为空');
    }

    final Archive archive;
    try {
      archive = ZipDecoder().decodeBytes(bytes);
    } catch (e) {
      throw EpubFormatException('不是有效的 EPUB 压缩包：$e');
    }

    final files = <String, ArchiveFile>{};
    for (final file in archive.files) {
      if (!file.isFile) continue;
      final key = _normalizePath(file.name);
      if (key.isEmpty) continue;
      files.putIfAbsent(key, () => file);
    }
    if (files.isEmpty) {
      throw const EpubFormatException('EPUB 压缩包内没有文件');
    }

    final opfPath = _locateOpf(files);
    if (opfPath == null) {
      throw const EpubFormatException('EPUB 缺少 content.opf 内容清单');
    }
    final opfFile = _findFile(files, opfPath);
    if (opfFile == null) {
      throw const EpubFormatException('EPUB 内容清单文件不存在');
    }

    final opfText = _readText(opfFile);
    final opfDocument = html_parser.parse(opfText);
    final package =
        opfDocument.querySelector('package') ?? opfDocument.documentElement;
    final metadata = package?.querySelector('metadata') ??
        opfDocument.querySelector('metadata');

    final title = _metadataText(metadata, const ['title']) ??
        _metadataText(opfDocument.documentElement, const ['title']) ??
        '';
    final author = _metadataText(metadata, const ['creator', 'author']) ?? '';

    final manifest = <String, _ManifestItem>{};
    final manifestNodes = package?.querySelectorAll('item') ??
        opfDocument.querySelectorAll('item');
    for (final node in manifestNodes) {
      final id = (node.attributes['id'] ?? '').trim();
      final href = (node.attributes['href'] ?? '').trim();
      if (id.isEmpty || href.isEmpty) continue;
      manifest[id] = _ManifestItem(
        path: _resolveRelative(opfPath, href),
        mediaType: (node.attributes['media-type'] ?? '').trim(),
        properties: (node.attributes['properties'] ?? '').trim(),
      );
    }

    final spinePaths = <String>[];
    final spineNodes =
        package?.querySelectorAll('itemref') ?? const <Element>[];
    for (final node in spineNodes) {
      final idref = (node.attributes['idref'] ?? '').trim();
      final item = manifest[idref];
      if (item != null && item.path.isNotEmpty) {
        spinePaths.add(item.path);
      }
    }
    if (spinePaths.isEmpty) {
      final fallback = manifest.values
          .where((item) => _isHtmlDocument(item.path))
          .map((item) => item.path)
          .toList()
        ..sort();
      spinePaths.addAll(fallback);
    }
    if (spinePaths.isEmpty) {
      throw const EpubFormatException('EPUB 的 spine 中没有可读章节');
    }

    final toc = _parseToc(
      files: files,
      manifest: manifest,
      package: package,
    );

    final chapters = <EpubChapter>[];
    final seenPaths = <String>{};
    for (final path in spinePaths) {
      if (!seenPaths.add(path)) continue;
      final file = _findFile(files, path);
      if (file == null) continue;
      if (path.toLowerCase().endsWith('.ncx')) continue;

      final text = _readText(file);
      final document = html_parser.parse(text);
      final body = document.body ?? document.documentElement;
      if (body == null) continue;

      final images = <String>[];
      for (final image in document.querySelectorAll('img')) {
        final raw = (image.attributes['src'] ??
                image.attributes['data-src'] ??
                image.attributes['data-original'] ??
                '')
            .trim();
        if (raw.isEmpty) continue;
        if (raw.startsWith('data:') || raw.startsWith('javascript:')) continue;
        final resolved = _resolveRelative(path, raw);
        if (_findFile(files, resolved) != null ||
            _findFile(files, raw) != null) {
          images.add(resolved);
        }
      }

      final content = HtmlReadableText.fromElement(
        body,
        imageMarker: '[插图]',
      );
      if (content.isEmpty && images.isEmpty) continue;
      final chapterTitle = toc[path] ??
          _extractChapterTitle(
            document: document,
            body: body,
            content: content,
            fallbackIndex: chapters.length + 1,
          );
      chapters.add(
        EpubChapter(
          title: chapterTitle,
          content: content,
          images: images,
          href: path,
        ),
      );
    }

    if (chapters.isEmpty) {
      throw const EpubFormatException('EPUB 中没有可读章节');
    }

    return EpubBook(
      title: title.isEmpty ? '未命名 EPUB' : title,
      author: author,
      chapters: chapters,
    );
  }

  // ------------------------------------------------------------ 容器与路径

  static String? _locateOpf(Map<String, ArchiveFile> files) {
    final container = _findFile(files, 'META-INF/container.xml');
    if (container != null) {
      final document = html_parser.parse(_readText(container));
      final rootfile = document.querySelector('rootfile') ??
          document.querySelector('rootfile, rootFile');
      final fullPath = (rootfile?.attributes['full-path'] ??
              rootfile?.attributes['fullpath'] ??
              '')
          .trim();
      if (fullPath.isNotEmpty) return _normalizePath(fullPath);
    }
    for (final path in files.keys) {
      if (path.toLowerCase().endsWith('.opf')) return path;
    }
    return null;
  }

  static Map<String, String> _parseToc({
    required Map<String, ArchiveFile> files,
    required Map<String, _ManifestItem> manifest,
    required Element? package,
  }) {
    final toc = <String, String>{};

    _ManifestItem? ncxItem;
    final tocId =
        (package?.querySelector('spine')?.attributes['toc'] ?? '').trim();
    if (tocId.isNotEmpty) ncxItem = manifest[tocId];
    ncxItem ??= _firstWhereOrNull(
      manifest.values,
      (item) =>
          item.mediaType.toLowerCase().contains('dtbncx') ||
          item.path.toLowerCase().endsWith('.ncx'),
    );

    if (ncxItem != null) {
      final file = _findFile(files, ncxItem.path);
      if (file != null) {
        final document = html_parser.parse(_readText(file));
        for (final navPoint in document.querySelectorAll('navPoint')) {
          final label = (navPoint.querySelector('navLabel')?.text ?? '').trim();
          final src =
              (navPoint.querySelector('content')?.attributes['src'] ?? '')
                  .trim();
          if (label.isEmpty || src.isEmpty) continue;
          final path = _resolveRelative(ncxItem.path, src);
          if (path.isNotEmpty) toc[path] = _oneLine(label);
        }
      }
    }

    _ManifestItem? navItem;
    for (final item in manifest.values) {
      if (item.properties
          .split(RegExp(r'\s+'))
          .any((value) => value.toLowerCase() == 'nav')) {
        navItem = item;
        break;
      }
      if (item.path.toLowerCase().endsWith('nav.xhtml') ||
          item.path.toLowerCase().endsWith('nav.html')) {
        navItem = item;
        break;
      }
    }
    if (navItem != null) {
      final file = _findFile(files, navItem.path);
      if (file != null) {
        final document = html_parser.parse(_readText(file));
        final navs = document.querySelectorAll('nav');
        for (final nav in navs) {
          final type =
              (nav.attributes['epub:type'] ?? nav.attributes['type'] ?? '')
                  .toLowerCase();
          if (type.isNotEmpty && !type.contains('toc')) continue;
          for (final anchor in nav.querySelectorAll('a[href]')) {
            final label = anchor.text.trim();
            final href = (anchor.attributes['href'] ?? '').trim();
            if (label.isEmpty || href.isEmpty) continue;
            final path = _resolveRelative(navItem.path, href);
            if (path.isNotEmpty) toc.putIfAbsent(path, () => _oneLine(label));
          }
        }
      }
    }

    return toc;
  }

  static String _extractChapterTitle({
    required Document document,
    required Element body,
    required String content,
    required int fallbackIndex,
  }) {
    for (final tag in const ['h1', 'h2', 'h3']) {
      final heading = body.querySelector(tag);
      final text = _oneLine(heading?.text ?? '');
      if (text.isNotEmpty) return text;
    }
    final documentTitle = _oneLine(document.querySelector('title')?.text ?? '');
    if (documentTitle.isNotEmpty) return documentTitle;
    final match =
        RegExp(r'第[零一二三四五六七八九十百千万0-9]+[章节回卷集][^\n]{0,40}').firstMatch(content);
    if (match != null) return match.group(0)!.trim();
    return '第 $fallbackIndex 节';
  }

  static String? _metadataText(Element? parent, List<String> names) {
    if (parent == null) return null;
    for (final child in parent.children) {
      final local = (child.localName ?? '').toLowerCase();
      final matches = names.any(
        (name) =>
            local == name.toLowerCase() ||
            local.endsWith(':${name.toLowerCase()}'),
      );
      if (!matches) continue;
      final text = child.text.trim();
      if (text.isNotEmpty) return text;
    }
    return null;
  }

  static ArchiveFile? _findFile(Map<String, ArchiveFile> files, String path) {
    final normalized = _normalizePath(path);
    final direct = files[normalized];
    if (direct != null) return direct;
    final lower = normalized.toLowerCase();
    for (final entry in files.entries) {
      if (entry.key.toLowerCase() == lower) return entry.value;
    }
    return null;
  }

  static String _readText(ArchiveFile file) {
    final content = file.content;
    if (content is Uint8List) {
      return utf8.decode(content, allowMalformed: true);
    }
    if (content is List<int>) {
      return utf8.decode(content, allowMalformed: true);
    }
    return content?.toString() ?? '';
  }

  /// 相对 OPF / 章节文件解析 manifest 与插图路径
  static String _resolveRelative(String baseFilePath, String href) {
    var value = href.trim().replaceAll('\\', '/');
    if (value.isEmpty) return '';
    final hash = value.indexOf('#');
    if (hash >= 0) value = value.substring(0, hash);
    final query = value.indexOf('?');
    if (query >= 0) value = value.substring(0, query);
    try {
      value = Uri.decodeFull(value);
    } catch (_) {
      // 保留原始编码，后续按文件名匹配
    }
    if (value.startsWith('/')) {
      return _normalizePath(value);
    }
    final base = _normalizePath(baseFilePath);
    final slash = base.lastIndexOf('/');
    final directory = slash >= 0 ? base.substring(0, slash + 1) : '';
    return _normalizePath('$directory$value');
  }

  static String _normalizePath(String raw) {
    var path = raw.trim().replaceAll('\\', '/');
    final hash = path.indexOf('#');
    if (hash >= 0) path = path.substring(0, hash);
    final query = path.indexOf('?');
    if (query >= 0) path = path.substring(0, query);
    try {
      path = Uri.decodeFull(path);
    } catch (_) {
      // 非法百分号编码时保留原文
    }
    final parts = <String>[];
    for (final segment in path.split('/')) {
      if (segment.isEmpty || segment == '.') continue;
      if (segment == '..') {
        if (parts.isNotEmpty) parts.removeLast();
        continue;
      }
      parts.add(segment);
    }
    return parts.join('/');
  }

  static bool _isHtmlDocument(String path) {
    final lower = path.toLowerCase();
    return lower.endsWith('.xhtml') ||
        lower.endsWith('.html') ||
        lower.endsWith('.htm');
  }

  static String _oneLine(String raw) {
    return raw.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  static _ManifestItem? _firstWhereOrNull(
    Iterable<_ManifestItem> items,
    bool Function(_ManifestItem) test,
  ) {
    for (final item in items) {
      if (test(item)) return item;
    }
    return null;
  }
}

class _ManifestItem {
  final String path;
  final String mediaType;
  final String properties;

  const _ManifestItem({
    required this.path,
    required this.mediaType,
    required this.properties,
  });
}
