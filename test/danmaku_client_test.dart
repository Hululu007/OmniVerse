import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:omniverse/core/danmaku/dandanplay_client.dart';

void main() {
  group('DartSha256 标准测试向量', () {
    test('空字符串', () {
      expect(
        DartSha256.hex(utf8.encode('')),
        'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
      );
    });

    test('abc', () {
      expect(
        DartSha256.hex(utf8.encode('abc')),
        'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
      );
    });

    test('The quick brown fox jumps over the lazy dog', () {
      expect(
        DartSha256.hex(
          utf8.encode('The quick brown fox jumps over the lazy dog'),
        ),
        'd7a8fbb307d7809469ca9abcb0082e4f8d5651e46d3cdb762d02d0bf37c9e592',
      );
    });

    test('跨越 512 位分组边界的长消息', () {
      expect(
        DartSha256.hex(
          utf8.encode(
            'abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq',
          ),
        ),
        '248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1',
      );
    });
  });

  group('弹弹Play API v2 签名', () {
    test('签名确定性且为 32 字节摘要的 Base64', () {
      final first = DandanplayClient.buildSignature(
        appId: 'app1',
        timestamp: 1700000000,
        path: '/api/v2/search/episodes',
        appSecret: 'secret',
      );
      final second = DandanplayClient.buildSignature(
        appId: 'app1',
        timestamp: 1700000000,
        path: '/api/v2/search/episodes',
        appSecret: 'secret',
      );

      expect(first, second);
      expect(base64Decode(first).length, 32);
      expect(first, 'Y6MB/hFccWZFkm2Qsw0FguxTJvuJjmNv2DZY10suNCo=');
    });

    test('不同时间戳 / 路径产生不同签名', () {
      final a = DandanplayClient.buildSignature(
        appId: 'app1',
        timestamp: 1700000000,
        path: '/api/v2/search/episodes',
        appSecret: 'secret',
      );
      final b = DandanplayClient.buildSignature(
        appId: 'app1',
        timestamp: 1700000001,
        path: '/api/v2/search/episodes',
        appSecret: 'secret',
      );
      final c = DandanplayClient.buildSignature(
        appId: 'app1',
        timestamp: 1700000000,
        path: '/api/v2/comment/123',
        appSecret: 'secret',
      );

      expect(a, isNot(b));
      expect(a, isNot(c));
    });

    test('未配置凭证时降级为匿名请求', () {
      final client = DandanplayClient();
      expect(client.hasCredentials, isFalse);
      expect(DandanplayClient.sha256Hex('abc'), startsWith('ba7816bf'));
    });
  });

  group('弹弹Play JSON 弹幕解析', () {
    test('解析 p 字段（时间, 模式, 颜色, 用户）并按时间排序', () {
      final json = <String, dynamic>{
        'count': 4,
        'comments': [
          {
            'cid': 3,
            'p': '7.0,4,16711680,user-c',
            'm': '底部固定',
          },
          {
            'cid': 1,
            'p': '12.5,1,16777215,user-a',
            'm': '前方高能',
          },
          {
            'cid': 2,
            'p': '3.25,5,255,user-b',
            'm': '顶部固定',
          },
          {
            'cid': 4,
            'p': 'invalid',
            'm': '无效条目',
          },
        ],
      };

      final items = DandanplayClient.parseCommentJson(json);
      expect(items.length, 3);

      expect(items[0].timeSec, 3.25);
      expect(items[0].mode, DanmakuMode.top);
      expect(items[0].colorValue, 255);
      expect(items[0].text, '顶部固定');

      expect(items[1].timeSec, 7.0);
      expect(items[1].mode, DanmakuMode.bottom);
      expect(items[1].colorValue, 0xFF0000);

      expect(items[2].timeSec, 12.5);
      expect(items[2].mode, DanmakuMode.scroll);
      expect(items[2].safeColorValue, 0xFFFFFF);
      expect(items[2].text, '前方高能');
    });

    test('兼容单条 comment 结构与十六进制色号', () {
      final items = DandanplayClient.parseCommentJson({
        'p': '1.5,1,0xFF00FF,user',
        'm': '单条弹幕\n第二行',
      });
      expect(items.length, 1);
      expect(items.single.timeSec, 1.5);
      expect(items.single.colorValue, 0xFF00FF);
      expect(items.single.text, '单条弹幕 第二行');
    });
  });

  group('B 站 XML 弹幕解析', () {
    test('解析滚动 / 顶部 / 底部模式并反转义实体', () {
      const xml = '''<?xml version="1.0" encoding="UTF-8"?>
<i>
  <chatid>12345</chatid>
  <d p="1.5,1,25,16777215,1700000000,0,abc,1">滚动 &amp; 测试</d>
  <d p="2.0,5,25,255,1700000000,0,abc,2">顶部&lt;弹幕&gt;</d>
  <d p="3.0,4,25,65280,1700000000,0,abc,3">底部弹幕</d>
  <d p="bad">忽略我</d>
  <d p="4.0,6,25,16777215,1700000000,0,abc,4">反向弹幕</d>
</i>''';

      final items = DandanplayClient.parseBiliXml(xml);
      expect(items.length, 4);

      expect(items[0].timeSec, 1.5);
      expect(items[0].mode, DanmakuMode.scroll);
      expect(items[0].colorValue, 0xFFFFFF);
      expect(items[0].text, '滚动 & 测试');

      expect(items[1].mode, DanmakuMode.top);
      expect(items[1].colorValue, 255);
      expect(items[1].text, '顶部<弹幕>');

      expect(items[2].mode, DanmakuMode.bottom);
      expect(items[2].colorValue, 0x00FF00);

      // 模式 6 按滚动处理
      expect(items[3].mode, DanmakuMode.scroll);
    });

    test('空字符串与无弹幕 XML 返回空列表', () {
      expect(DandanplayClient.parseBiliXml(''), isEmpty);
      expect(
        DandanplayClient.parseBiliXml('<i><chatid>1</chatid></i>'),
        isEmpty,
      );
    });
  });
}
