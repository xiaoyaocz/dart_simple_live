import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:simple_live_app/app/controller/base_controller.dart';
import 'package:simple_live_app/app/log.dart';
import 'package:simple_live_app/services/douyin_account_service.dart';

class DouyinWebLoginController extends BaseController {
  static const _loginUrl = "https://www.douyin.com/";
  static const _userAgent =
      "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 "
      "(KHTML, like Gecko) Chrome/125.0.0.0 Safari/537.36 Edg/125.0.0.0";

  /// 移动端 WebView 伪装桌面浏览器指纹：抖音登录弹窗检测到触屏/Android
  /// 会隐藏扫码登录（只留验证码/密码，甚至提示使用抖音 APP），
  /// 在页面脚本执行前把触摸与 Client Hints 改成 Windows 桌面。
  static const String desktopBrowserProfileScript = """
(() => {
  const defineGetter = (obj, key, value) => {
    try {
      Object.defineProperty(obj, key, { get: () => value, configurable: true });
    } catch (_) {}
  };
  defineGetter(Navigator.prototype, 'maxTouchPoints', 0);
  defineGetter(Navigator.prototype, 'platform', 'Win32');
  const uaBrands = [
    { brand: 'Chromium', version: '125' },
    { brand: 'Microsoft Edge', version: '125' },
    { brand: 'Not.A/Brand', version: '24' },
  ];
  const uaData = {
    brands: uaBrands,
    mobile: false,
    platform: 'Windows',
    getHighEntropyValues: () => Promise.resolve({
      architecture: 'x86',
      bitness: '64',
      brands: uaBrands,
      fullVersionList: uaBrands,
      mobile: false,
      model: '',
      platform: 'Windows',
      platformVersion: '15.0.0',
      uaFullVersion: '125.0.0.0',
      wow64: false,
    }),
  };
  defineGetter(Navigator.prototype, 'userAgentData', uaData);
  for (const proto of [Window.prototype, Document.prototype, HTMLElement.prototype]) {
    try { delete proto.ontouchstart; } catch (_) {}
    try { defineGetter(proto, 'ontouchstart', undefined); } catch (_) {}
  }
  try {
    const rawMatchMedia = window.matchMedia.bind(window);
    window.matchMedia = (query) => {
      let q = query;
      q = q.replace(/pointer\\s*:\\s*(coarse|none)/g, 'pointer: fine');
      q = q.replace(/hover\\s*:\\s*none/g, 'hover: hover');
      return rawMatchMedia(q);
    };
  } catch (_) {}
})();
""";

  /// 自动点开页面右上角「登录」，直接展示扫码弹窗；已出现扫码登录则停止。
  static const String _openLoginDialogScript = """
(() => {
  if (window.__simpleLiveLoginPolling) return;
  window.__simpleLiveLoginPolling = true;
  let attempts = 0;
  let clickedAt = 0;
  const hasQrTab = () =>
    !!document.body && document.body.innerText.includes('扫码登录');
  const findLoginButton = () => {
    const nodes = document.querySelectorAll('button,div,span,p,a');
    for (const el of nodes) {
      if (el.children.length > 0 || el.textContent.trim() !== '登录') continue;
      const rect = el.getBoundingClientRect();
      if (rect.width > 0 &&
          rect.height > 0 &&
          rect.top < 160 &&
          rect.right > window.innerWidth * 0.6) {
        return el;
      }
    }
    return null;
  };
  const timer = setInterval(() => {
    attempts += 1;
    if (hasQrTab()) {
      clearInterval(timer);
      return;
    }
    if (Date.now() - clickedAt > 2500) {
      const button = findLoginButton();
      if (button) {
        button.click();
        clickedAt = Date.now();
      }
    }
    if (attempts >= 15) clearInterval(timer);
  }, 1000);
})();
""";

  InAppWebViewController? webViewController;
  final CookieManager cookieManager = CookieManager.instance();
  final progress = 0.0.obs;
  final checking = false.obs;

  void onWebViewCreated(InAppWebViewController controller) {
    webViewController = controller;
    controller.loadUrl(
      urlRequest: URLRequest(url: WebUri(_loginUrl)),
    );
  }

  void onProgressChanged(InAppWebViewController controller, int value) {
    progress.value = value / 100;
  }

  void onLoadStop(InAppWebViewController controller, Uri? uri) async {
    progress.value = 1;
    await saveCookie(silent: true);
    // 未登录时自动打开登录弹窗，避免用户找不到右上角登录入口
    final cookie = await _readCookie();
    if (!_hasLoginState(cookie)) {
      await controller.evaluateJavascript(source: _openLoginDialogScript);
    }
  }

  Future<void> reload() async {
    await webViewController?.reload();
  }

  Future<void> saveCookie({bool silent = false}) async {
    if (checking.value) {
      return;
    }
    checking.value = true;
    try {
      final cookie = await _readCookie();
      if (cookie.isEmpty) {
        if (!silent) {
          SmartDialog.showToast("未读取到抖音 Cookie");
        }
        return;
      }
      if (!_hasLoginState(cookie)) {
        if (!silent) {
          SmartDialog.showToast("还没有检测到登录态，请先在页面中完成抖音登录");
        }
        return;
      }
      DouyinAccountService.instance.setCookie(cookie);
      SmartDialog.showToast("抖音登录态已保存，可用于搜索");
      Get.back();
    } catch (e) {
      Log.e("保存抖音 Cookie 失败：$e", StackTrace.current);
      if (!silent) {
        SmartDialog.showToast("保存失败：$e");
      }
    } finally {
      checking.value = false;
    }
  }

  Future<String> _readCookie() async {
    final values = <String, String>{};
    for (final url in const [
      "https://www.douyin.com",
      "https://douyin.com",
      "https://live.douyin.com",
    ]) {
      final cookies = await cookieManager.getCookies(url: WebUri(url));
      for (final item in cookies) {
        final name = item.name.trim();
        final value = item.value.trim();
        if (name.isNotEmpty && value.isNotEmpty) {
          values.putIfAbsent(name, () => value);
        }
      }
    }
    return values.entries.map((e) => "${e.key}=${e.value}").join("; ");
  }

  bool _hasLoginState(String cookie) {
    final lower = cookie.toLowerCase();
    return lower.contains("sessionid=") ||
        lower.contains("sid_guard=") ||
        lower.contains("sid_tt=") ||
        lower.contains("uid_tt=") ||
        lower.contains("login_status=1");
  }

  String get userAgent => _userAgent;
}
