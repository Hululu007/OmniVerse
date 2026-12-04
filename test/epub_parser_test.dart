import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omniverse/core/readers/epub_parser.dart';

ArchiveFile _textFile(String name, String content) {
  final bytes = utf8.encode(content);
  return ArchiveFile(name, bytes.length, bytes);
}

Uint8List _zip(List<ArchiveFile> files) {
  final archive = Archive();
  for (final file in files) {
    archive.addFile(file);
  }
  final encoded = ZipEncoder().encode(archive);
  if (encoded == null) {
    throw StateError('ZipEncoder 未能生成压缩包');
  }
  return Uint8List.fromList(encoded);
}

Uint8List _buildMiniEpub() {
  return _zip([
    _textFile('mimetype', 'application/epub+zip'),
    _textFile(
      'META-INF/container.xml',
      '''<?xml version="1.0" encoding="UTF-8"?>
<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
  <rootfiles>
    <rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/>
  </rootfiles>
</container>
''',
    ),
    _textFile(
      'OEBPS/content.opf',
      '''<?xml version="1.0" encoding="UTF-8"?>
<package xmlns="http://www.idpf.org/2007/opf" version="2.0">
  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
    <dc:title>迷你测试书</dc:title>
    <dc:creator>测试作者</dc:creator>
  </metadata>
  <manifest>
    <item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/>
    <item id="ch1" href="Text/chapter1.xhtml" media-type="application/xhtml+xml"/>
    <item id="ch2" href="Text/chapter2.xhtml" media-type="application/xhtml+xml"/>
    <item id="pic" href="Images/pic.jpg" media-type="image/jpeg"/>
  </manifest>
  <spine toc="ncx">
    <itemref idref="ch1"/>
    <itemref idref="ch2"/>
  </spine>
</package>
''',
    ),
    _textFile(
      'OEBPS/toc.ncx',
      '''<?xml version="1.0" encoding="UTF-8"?>
<ncx xmlns="http://www.daisy.org/z3986/2005/ncx/" version="2005-1">
  <navMap>
    <navPoint id="n1">
      <navLabel><text>第一章 起点</text></navLabel>
      <content src="Text/chapter1.xhtml"/>
    </navPoint>
    <navPoint id="n2">
      <navLabel><text>第二章 转折</text></navLabel>
      <content src="Text/chapter2.xhtml#top"/>
    </navPoint>
  </navMap>
</ncx>
''',
    ),
    _textFile(
      'OEBPS/Text/chapter1.xhtml',
      '''<?xml version="1.0" encoding="UTF-8"?>
<html xmlns="http://www.w3.org/1999/xhtml">
<head><title>第一章 起点</title></head>
<body>
  <h1>第一章 起点</h1>
  <p>这是第一段正文。</p>
  <p>第二段正文</p>
  <script>alert('bad')</script>
</body>
</html>
''',
    ),
    _textFile(
      'OEBPS/Text/chapter2.xhtml',
      '''<?xml version="1.0" encoding="UTF-8"?>
<html xmlns="http://www.w3.org/1999/xhtml">
<head><title>第二章 转折</title></head>
<body>
  <h1>第二章 转折</h1>
  <p>故事继续发展。</p>
  <img src="../Images/pic.jpg" alt="插图"/>
</body>
</html>
''',
    ),
    ArchiveFile(
      'OEBPS/Images/pic.jpg',
      3,
      Uint8List.fromList([1, 2, 3]),
    ),
  ]);
}

Uint8List _buildEpubWithoutToc() {
  return _zip([
    _textFile(
      'META-INF/container.xml',
      '''<container><rootfiles><rootfile full-path="book.opf"/></rootfiles></container>''',
    ),
    _textFile(
      'book.opf',
      '''<package>
  <metadata><title>无目录书</title></metadata>
  <manifest>
    <item id="c1" href="c1.xhtml" media-type="application/xhtml+xml"/>
    <item id="c2" href="c2.xhtml" media-type="application/xhtml+xml"/>
  </manifest>
  <spine><itemref idref="c1"/><itemref idref="c2"/></spine>
</package>''',
    ),
    _textFile(
      'c1.xhtml',
      '<html><body><h1>第一章 自述</h1><p>第一章内容。</p></body></html>',
    ),
    _textFile(
      'c2.xhtml',
      '<html><body><h2>第二章 继续</h2><p>第二章内容。</p></body></html>',
    ),
  ]);
}

Uint8List _buildEpubWithNav() {
  return _zip([
    _textFile(
      'META-INF/container.xml',
      '''<container><rootfiles><rootfile full-path="EPUB/package.opf"/></rootfiles></container>''',
    ),
    _textFile(
      'EPUB/package.opf',
      '''<package>
  <metadata><title>EPUB3 导航书</title><dc:creator xmlns:dc="http://purl.org/dc/elements/1.1/">导航作者</dc:creator></metadata>
  <manifest>
    <item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>
    <item id="c1" href="ch1.xhtml" media-type="application/xhtml+xml"/>
    <item id="c2" href="ch2.xhtml" media-type="application/xhtml+xml"/>
  </manifest>
  <spine><itemref idref="c1"/><itemref idref="c2"/></spine>
</package>''',
    ),
    _textFile(
      'EPUB/nav.xhtml',
      '''<html><body>
  <nav epub:type="toc">
    <ol>
      <li><a href="ch1.xhtml">导航第一章</a></li>
      <li><a href="ch2.xhtml">导航第二章</a></li>
    </ol>
  </nav>
</body></html>''',
    ),
    _textFile(
      'EPUB/ch1.xhtml',
      '<html><body><h1>实际标题一</h1><p>正文一。</p></body></html>',
    ),
    _textFile(
      'EPUB/ch2.xhtml',
      '<html><body><h2>实际标题二</h2><p>正文二。</p></body></html>',
    ),
  ]);
}

void main() {
  group('EpubParser 标准迷你 EPUB', () {
    test('解析书名、作者、目录标题、正文与插图', () {
      final book = EpubParser.parseBytes(_buildMiniEpub());

      expect(book.title, '迷你测试书');
      expect(book.author, '测试作者');
      expect(book.chapters.length, 2);

      expect(book.chapters[0].title, '第一章 起点');
      expect(book.chapters[0].content, contains('这是第一段正文。'));
      expect(book.chapters[0].content, contains('第二段正文'));
      expect(book.chapters[0].content, isNot(contains('alert')));
      expect(book.chapters[0].content, isNot(contains('<p>')));
      expect(book.chapters[0].images, isEmpty);

      expect(book.chapters[1].title, '第二章 转折');
      expect(book.chapters[1].content, contains('故事继续发展。'));
      expect(book.chapters[1].content, contains('[插图]'));
      expect(book.chapters[1].images, ['OEBPS/Images/pic.jpg']);
      expect(book.chapters[1].href, 'OEBPS/Text/chapter2.xhtml');
    });

    test('EPUB3 nav.xhtml 目录优先于章节 h1 标题', () {
      final book = EpubParser.parseBytes(_buildEpubWithNav());

      expect(book.title, 'EPUB3 导航书');
      expect(book.author, '导航作者');
      expect(book.chapters.length, 2);
      expect(book.chapters[0].title, '导航第一章');
      expect(book.chapters[1].title, '导航第二章');
      expect(book.chapters[0].content, contains('正文一。'));
    });

    test('缺少 toc.ncx 时用 h1/h2 兜底提取章节标题', () {
      final book = EpubParser.parseBytes(_buildEpubWithoutToc());

      expect(book.title, '无目录书');
      expect(book.author, isEmpty);
      expect(book.chapters.length, 2);
      expect(book.chapters[0].title, '第一章 自述');
      expect(book.chapters[1].title, '第二章 继续');
    });
  });

  group('EpubParser 容错', () {
    test('非压缩包字节抛出 EpubFormatException', () {
      expect(
        () =>
            EpubParser.parseBytes(Uint8List.fromList(utf8.encode('not a zip'))),
        throwsA(isA<EpubFormatException>()),
      );
    });

    test('空字节抛出 EpubFormatException', () {
      expect(
        () => EpubParser.parseBytes(Uint8List(0)),
        throwsA(isA<EpubFormatException>()),
      );
    });

    test('压缩包内缺少 OPF 内容清单时抛出 EpubFormatException', () {
      final bytes = _zip([
        _textFile('mimetype', 'application/epub+zip'),
        _textFile('readme.txt', 'not an epub'),
      ]);
      expect(
        () => EpubParser.parseBytes(bytes),
        throwsA(isA<EpubFormatException>()),
      );
    });

    test('container.xml 指向不存在的 OPF 时抛出 EpubFormatException', () {
      final bytes = _zip([
        _textFile(
          'META-INF/container.xml',
          '<container><rootfiles><rootfile full-path="missing.opf"/></rootfiles></container>',
        ),
      ]);
      expect(
        () => EpubParser.parseBytes(bytes),
        throwsA(isA<EpubFormatException>()),
      );
    });

    test('spine 为空且没有可读 XHTML 时抛出 EpubFormatException', () {
      final bytes = _zip([
        _textFile(
          'META-INF/container.xml',
          '<container><rootfiles><rootfile full-path="book.opf"/></rootfiles></container>',
        ),
        _textFile(
            'book.opf', '<package><metadata/><manifest/><spine/></package>'),
      ]);
      expect(
        () => EpubParser.parseBytes(bytes),
        throwsA(isA<EpubFormatException>()),
      );
    });
  });
}
