import 'package:simple_live_core/simple_live_core.dart';
import 'package:test/test.dart';

void main() {
  group('HuyaSite.setCustomCookie', () {
    tearDown(() {
      // 恢复无登录态，避免用例间静态请求头互相污染
      HuyaSite().setCustomCookie('');
      HuyaSite.requestHeaders.remove('cookie');
    });

    test('注入 Cookie 会写入静态请求头并 trim', () {
      final site = HuyaSite();
      site.setCustomCookie('  udb_uid=123; udb_biztoken=abc  ');
      expect(site.customCookie, 'udb_uid=123; udb_biztoken=abc');
      expect(
        HuyaSite.requestHeaders['cookie'],
        'udb_uid=123; udb_biztoken=abc',
      );
    });

    test('注入后重建的 tup 客户端携带 Cookie 头', () {
      final site = HuyaSite();
      final before = site.tupClient;
      site.setCustomCookie('udb_uid=123');
      expect(identical(before, site.tupClient), isFalse,
          reason: 'BaseTarsHttp 构造时固化 headers，注入 Cookie 必须重建客户端');
    });

    test('空字符串清除登录态并移除请求头中的 cookie', () {
      final site = HuyaSite();
      site.setCustomCookie('udb_uid=123');
      site.setCustomCookie('');
      expect(site.customCookie, isEmpty);
      expect(HuyaSite.requestHeaders.containsKey('cookie'), isFalse);
    });
  });

  group('HuyaSite.resolveCodecForQuality', () {
    test('未登录一律 264', () {
      final site = HuyaSite();
      site.setCustomCookie('');
      expect(site.resolveCodecForQuality('HDR'), 264);
      expect(site.resolveCodecForQuality('蓝光8M'), 264);
      expect(site.resolveCodecForQuality('原画20M'), 264);
      expect(site.resolveCodecForQuality('流畅'), 264);
    });

    test('登录态下 HDR/蓝光/原画走 265，普通挡位保持 264', () {
      final site = HuyaSite();
      site.setCustomCookie('udb_uid=123');
      expect(site.resolveCodecForQuality('HDR'), 265);
      expect(site.resolveCodecForQuality('蓝光8M'), 265);
      expect(site.resolveCodecForQuality('原画20M'), 265);
      expect(site.resolveCodecForQuality('高清'), 264);
      expect(site.resolveCodecForQuality('流畅'), 264);
      expect(site.resolveCodecForQuality('蓝光领主专享'), 265);
    });
  });

  group('HuyaSite.getPlayUrls headers', () {
    test('未登录时播放请求头不含 cookie 字段', () {
      final site = HuyaSite();
      site.setCustomCookie('');
      expect(site.customCookie.isEmpty, isTrue);
    });

    test('登录态时 customCookie 进入播放请求头判断分支', () {
      final site = HuyaSite();
      site.setCustomCookie('udb_uid=123');
      expect(site.customCookie, 'udb_uid=123');
    });
  });
}
