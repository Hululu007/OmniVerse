import 'package:html/dom.dart';

/// 把 HTML 容器转换为干净、适合阅读的纯文本：
/// - 跳过 `script` / `style` / `noscript` 等不可见节点
/// - `<br>` 转为单换行，块级元素之间保留空行
/// - 合并多余空格与空行，避免网页缩进污染正文
class HtmlReadableText {
  const HtmlReadableText._();

  static const Set<String> _skipTags = {
    'script',
    'style',
    'noscript',
    'iframe',
    'svg',
    'canvas',
    'form',
    'button',
    'input',
    'select',
    'textarea',
    'template',
  };

  static const Set<String> _blockTags = {
    'address',
    'article',
    'aside',
    'blockquote',
    'dd',
    'div',
    'dl',
    'dt',
    'fieldset',
    'figcaption',
    'figure',
    'footer',
    'h1',
    'h2',
    'h3',
    'h4',
    'h5',
    'h6',
    'header',
    'hr',
    'li',
    'main',
    'nav',
    'ol',
    'p',
    'pre',
    'section',
    'table',
    'tbody',
    'td',
    'tfoot',
    'th',
    'thead',
    'tr',
    'ul',
  };

  /// 提取 [root] 下的可读文本；[imageMarker] 非空时把图片替换为标记行
  static String fromElement(Element? root, {String? imageMarker}) {
    if (root == null) return '';
    final buffer = StringBuffer();
    _write(root, buffer, imageMarker);
    return normalize(buffer.toString());
  }

  static void _write(Node node, StringBuffer buffer, String? imageMarker) {
    if (node is Element) {
      final tag = node.localName?.toLowerCase() ?? '';
      if (_skipTags.contains(tag)) return;
      if (tag == 'br') {
        buffer.write('\n');
        return;
      }
      if (tag == 'img') {
        if (imageMarker != null) {
          buffer.write('\n$imageMarker\n');
        }
        return;
      }
      final isBlock = _blockTags.contains(tag);
      if (isBlock) buffer.write('\n');
      for (final child in node.nodes) {
        _write(child, buffer, imageMarker);
      }
      if (isBlock) buffer.write('\n');
      return;
    }

    final text = node.text;
    if (text == null || text.trim().isEmpty) return;
    // 行内文本中的换行/缩进统一折叠为单个空格，段落边界由块级标签负责
    buffer.write(
        text.replaceAll('\u00a0', ' ').replaceAll(RegExp(r'[ \t\r\n]+'), ' '));
  }

  /// 统一换行、去除行首尾空白、把连续空行压缩为最多一个空行
  static String normalize(String raw) {
    if (raw.isEmpty) return '';
    var text = raw
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n')
        .replaceAll('\u00a0', ' ');
    final lines = text.split('\n').map((line) {
      return line.replaceAll(RegExp(r'[ \t]+'), ' ').trim();
    }).toList();
    text = lines.join('\n');
    text = text.replaceAll(RegExp(r'\n{3,}'), '\n\n');
    return text.trim();
  }
}
