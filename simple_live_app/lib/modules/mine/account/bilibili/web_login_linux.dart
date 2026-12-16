import 'package:flutter/material.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:simple_live_app/app/controller/base_controller.dart';
import 'package:simple_live_app/app/log.dart';
import 'package:simple_live_app/routes/route_path.dart';
import 'package:simple_live_app/services/bilibili_account_service.dart';
import 'package:webview_all/webview_all.dart';

/// Linux 端B站网页登录（webview_all/WebKitGTK），其余平台走 flutter_inappwebview
class BiliBiliWebLoginControllerLinux extends BaseController {
  static const _loginUrl = "https://passport.bilibili.com/login";
  static const _userAgent =
      "Mozilla/5.0 (iPhone; CPU iPhone OS 13_2_3 like Mac OS X) "
      "AppleWebKit/605.1.15 (KHTML, like Gecko) Version/13.0.3 Mobile/15E148 Safari/604.1 Edg/118.0.0.0";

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
          await logined(silent: true);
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

  void toQRLogin() async {
    await Get.toNamed(RoutePath.kBiliBiliQRLogin);
    Get.back();
  }

  Future<bool> logined({bool silent = false}) async {
    if (checking.value) {
      return false;
    }
    checking.value = true;
    try {
      final values = <String, String>{};
      for (final url in const [
        "https://www.bilibili.com",
        "https://passport.bilibili.com",
        "https://m.bilibili.com",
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
      if (!values.containsKey("SESSDATA")) {
        if (!silent) {
          SmartDialog.showToast("还没有检测到登录态，请先在页面中完成B站登录");
        }
        return false;
      }
      final cookieStr = values.entries.map((e) => "${e.key}=${e.value}").join(";");
      Log.i(cookieStr);
      BiliBiliAccountService.instance.setCookie(cookieStr);
      await BiliBiliAccountService.instance.loadUserInfo();
      SmartDialog.showToast("B站登录态已保存");
      Get.back();
      return true;
    } catch (e) {
      Log.e("保存B站 Cookie 失败：$e", StackTrace.current);
      if (!silent) {
        SmartDialog.showToast("保存失败：$e");
      }
      return false;
    } finally {
      checking.value = false;
    }
  }
}

class BiliBiliWebLoginPageLinux extends GetView<BiliBiliWebLoginControllerLinux> {
  const BiliBiliWebLoginPageLinux({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text("哔哩哔哩账号登录"),
        actions: [
          IconButton(
            tooltip: "刷新",
            onPressed: controller.reload,
            icon: const Icon(Icons.refresh),
          ),
          TextButton.icon(
            onPressed: controller.toQRLogin,
            icon: const Icon(Icons.qr_code),
            label: const Text("二维码登录"),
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
              leading: Icon(Icons.account_circle_outlined),
              title: Text("在页面中登录B站账号（扫码/账密均可），登录成功后会自动保存 Cookie。"),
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
