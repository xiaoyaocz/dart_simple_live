import 'package:flutter/material.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:simple_live_app/app/controller/base_controller.dart';
import 'package:simple_live_app/app/log.dart';
import 'package:simple_live_app/services/huya_account_service.dart';
import 'package:webview_all/webview_all.dart';

/// Linux 端虎牙网页登录（webview_all/WebKitGTK），其余平台走 flutter_inappwebview
class HuyaWebLoginControllerLinux extends BaseController {
  static const _loginUrl = "https://www.huya.com/";
  static const _userAgent =
      "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 "
      "(KHTML, like Gecko) Chrome/125.0.0.0 Safari/537.36 Edg/125.0.0.0";

  WebViewController? webViewController;
  final WebViewCookieManager cookieManager = WebViewCookieManager();
  final progress = 0.0.obs;
  final checking = false.obs;
  Future<WebViewController>? _controllerFuture;

  // 缓存创建 Future，避免 FutureBuilder 重建时重复创建 controller
  Future<WebViewController> ensureController() =>
      _controllerFuture ??= createController();

  Future<WebViewController> createController() async {
    final controller = WebViewController();
    await controller.setJavaScriptMode(JavaScriptMode.unrestricted);
    await controller.setUserAgent(_userAgent);
    await controller.setNavigationDelegate(
      NavigationDelegate(
        onPageStarted: (_) => progress.value = 0,
        onProgress: (value) => progress.value = value / 100,
        onPageFinished: (_) async {
          progress.value = 1;
          await saveCookie(silent: true);
        },
      ),
    );
    webViewController = controller;
    await controller.loadRequest(Uri.parse(_loginUrl));
    return controller;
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
          SmartDialog.showToast("未读取到虎牙 Cookie");
        }
        return;
      }
      if (!_hasLoginState(cookie)) {
        if (!silent) {
          SmartDialog.showToast("还没有检测到登录态，请先在页面中完成虎牙登录");
        }
        return;
      }
      HuyaAccountService.instance.setCookie(cookie);
      SmartDialog.showToast("虎牙登录态已保存，会员清晰度挡位已解锁");
      Get.back();
    } catch (e) {
      Log.e("保存虎牙 Cookie 失败：$e", StackTrace.current);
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
      "https://www.huya.com",
      "https://huya.com",
      "https://du.huya.com",
    ]) {
      final cookies = await cookieManager.getCookies(domain: Uri.parse(url));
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
    return lower.contains("udb_biztoken=") ||
        lower.contains("yyuid=") ||
        lower.contains("udb_cred=");
  }
}

class HuyaWebLoginPageLinux extends GetView<HuyaWebLoginControllerLinux> {
  const HuyaWebLoginPageLinux({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text("虎牙网页登录"),
        actions: [
          IconButton(
            tooltip: "刷新",
            onPressed: controller.reload,
            icon: const Icon(Icons.refresh),
          ),
          TextButton.icon(
            onPressed: () => controller.saveCookie(),
            icon: const Icon(Icons.save_outlined),
            label: const Text("保存"),
          ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(3),
          child: Obx(() {
            final progress = controller.progress.value;
            if (progress >= 1) {
              return const SizedBox(height: 3);
            }
            return LinearProgressIndicator(minHeight: 3, value: progress);
          }),
        ),
      ),
      body: Column(
        children: [
          Material(
            color: Theme.of(context).colorScheme.surfaceContainerHighest,
            child: const ListTile(
              dense: true,
              leading: Icon(Icons.qr_code_scanner),
              title: Text("在页面中登录虎牙账号（扫码/验证码均可），登录成功后会自动保存 Cookie，用于解锁会员清晰度挡位。"),
            ),
          ),
          Expanded(
            child: FutureBuilder<WebViewController>(
              future: controller.ensureController(),
              builder: (context, snapshot) {
                if (!snapshot.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                return WebViewWidget(controller: snapshot.data!);
              },
            ),
          ),
        ],
      ),
    );
  }
}
