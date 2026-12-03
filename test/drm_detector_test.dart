import 'package:flutter_test/flutter_test.dart';
import 'package:omniverse/core/sources/sniffer/drm_detector.dart';

void main() {
  group('DrmDetector - HLS (.m3u8)', () {
    test('plain HLS stream is nativePlayable', () {
      const m3u8 = '''
#EXTM3U
#EXT-X-VERSION:3
#EXT-X-TARGETDURATION:6
#EXTINF:6.0,
seg_001.ts
#EXT-X-ENDLIST
''';
      final res = DrmDetector.inspectHlsManifest(m3u8);
      expect(res.verdict, DrmVerdict.nativePlayable);
      expect(res.isDrm, isFalse);
    });

    test('standard HLS AES-128 without DRM KEYFORMAT is nativePlayable', () {
      const m3u8 = '''
#EXTM3U
#EXT-X-VERSION:3
#EXT-X-KEY:METHOD=AES-128,URI="https://cdn.example.com/key.bin"
#EXTINF:5.0,
seg_001.ts
''';
      final res = DrmDetector.inspectHlsManifest(m3u8);
      expect(res.verdict, DrmVerdict.nativePlayable);
      expect(res.isDrm, isFalse);
    });

    test('SAMPLE-AES with FairPlay KEYFORMAT is drmProtected', () {
      const m3u8 = '''
#EXTM3U
#EXT-X-KEY:METHOD=SAMPLE-AES,URI="skd://fps.example.com/123",KEYFORMAT="com.apple.streamingkeydelivery"
#EXTINF:6.0,
seg_001.ts
''';
      final res = DrmDetector.inspectHlsManifest(m3u8);
      expect(res.verdict, DrmVerdict.drmProtected);
      expect(res.detectedSystem, 'FairPlay');
    });

    test('Widevine UUID KEYFORMAT is drmProtected', () {
      const m3u8 = '''
#EXTM3U
#EXT-X-SESSION-KEY:METHOD=SAMPLE-AES-CTR,KEYFORMAT="urn:uuid:edef8ba9-79d6-4ace-a3c8-27dcd51d21ed",URI="data:text/plain;base64,AAAA"
''';
      final res = DrmDetector.inspectHlsManifest(m3u8);
      expect(res.verdict, DrmVerdict.drmProtected);
      expect(res.detectedSystem, 'Widevine');
    });

    test('ChinaDRM UUID KEYFORMAT is drmProtected', () {
      const m3u8 = '''
#EXTM3U
#EXT-X-KEY:METHOD=SAMPLE-AES,KEYFORMAT="urn:uuid:3d5e6d35-9b9a-41e8-b843-dd3c6e72c42c",URI="https://drm.example.cn/lic"
''';
      final res = DrmDetector.inspectHlsManifest(m3u8);
      expect(res.verdict, DrmVerdict.drmProtected);
      expect(res.detectedSystem, 'ChinaDRM');
    });
  });

  group('DrmDetector - DASH (.mpd) & EME', () {
    test('plain MPD without ContentProtection is nativePlayable', () {
      const mpd = '''
<MPD xmlns="urn:mpeg:dash:schema:mpd:2011">
  <Period><AdaptationSet mimeType="video/mp4"/></Period>
</MPD>
''';
      final res = DrmDetector.inspectDashManifest(mpd);
      expect(res.verdict, DrmVerdict.nativePlayable);
    });

    test('MPD with ContentProtection Widevine is drmProtected', () {
      const mpd = '''
<MPD xmlns="urn:mpeg:dash:schema:mpd:2011">
  <Period>
    <AdaptationSet mimeType="video/mp4">
      <ContentProtection schemeIdUri="urn:uuid:edef8ba9-79d6-4ace-a3c8-27dcd51d21ed"/>
    </AdaptationSet>
  </Period>
</MPD>
''';
      final res = DrmDetector.inspectDashManifest(mpd);
      expect(res.verdict, DrmVerdict.drmProtected);
      expect(res.detectedSystem, 'Widevine');
    });

    test('EME requestMediaKeySystemAccess signal triggers drmProtected', () {
      final res = DrmDetector.inspectEmeKeySystem('com.widevine.alpha');
      expect(res.verdict, DrmVerdict.drmProtected);
      expect(res.detectedSystem, 'Widevine');
    });
  });
}
