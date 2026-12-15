import 'package:flutter/material.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:simple_live_app/app/controller/base_controller.dart';
import 'package:simple_live_app/app/log.dart';
import 'package:simple_live_app/services/kuaishou_account_service.dart';
import 'package:webview_all/webview_all.dart';

/// Linux 端快手网页登录（webview_all/WebKitGTK），其余平台走 flutter_inappwebview
class KuaishouWebLoginControllerLinux extends BaseController {
  static const _loginUrl = "https://live.kuaishou.com/";
  static const _desktopChromeUserAgent =
      "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 "
      "(KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36";

  WebViewController? webViewController;
  final WebViewCookieManager cookieManager = WebViewCookieManager();
  final progress = 0.0.obs;
  final checking = false.obs;
  final errorMessage = "".obs;
  Future<WebViewController>? _controllerFuture;

  // 缓存创建 Future，避免 FutureBuilder 重建时重复创建 controller
  Future<WebViewController> ensureController() =>
      _controllerFuture ??= createController();

  Future<WebViewController> createController() async {
    final controller = WebViewController();
    await controller.setJavaScriptMode(JavaScriptMode.unrestricted);
    await controller.setUserAgent(_desktopChromeUserAgent);
    await controller.setNavigationDelegate(
      NavigationDelegate(
        onPageStarted: (_) {
          progress.value = 0;
          errorMessage.value = "";
        },
        onProgress: (value) => progress.value = value / 100,
        onPageFinished: (_) => progress.value = 1,
        onWebResourceError: (error) {
          progress.value = 1;
          errorMessage.value = error.description;
        },
        onHttpError: (error) {
          progress.value = 1;
          errorMessage.value = "HTTP ${error.response?.statusCode ?? "-"}";
        },
      ),
    );
    webViewController = controller;
    await controller.loadRequest(Uri.parse(_loginUrl));
    return controller;
  }

  Future<void> reload() async {
    errorMessage.value = "";
    await webViewController?.reload();
  }

  Future<void> saveCookie({
    bool silent = false,
    bool autoClose = true,
  }) async {
    if (checking.value) {
      return;
    }
    checking.value = true;
    try {
      final snapshot = await _readCookie();
      var cookie = snapshot.cookie;
      final localStorageKww = await _readKww();
      if (localStorageKww.isNotEmpty &&
          _readCookieValue(cookie, 'kwfv1').isEmpty) {
        final encodedKww = Uri.encodeComponent(localStorageKww);
        cookie =
            cookie.isEmpty ? 'kwfv1=$encodedKww' : '$cookie; kwfv1=$encodedKww';
      }
      final kww = localStorageKww.isNotEmpty
          ? localStorageKww
          : _readCookieValue(cookie, 'kwfv1');
      if (cookie.isEmpty) {
        if (!silent) {
          SmartDialog.showToast("未读取到快手 Cookie");
        }
        return;
      }
      KuaishouAccountService.instance.setCookie(
        cookie,
        kww: kww,
        expiresAt: snapshot.expiresAt,
      );
      if (kww.isEmpty) {
        if (!silent || autoClose) {
          SmartDialog.showToast("Cookie 已保存，但未获取到 kwfv1；请刷新页面或完成验证后再保存");
        }
        return;
      }
      if (!silent || autoClose) {
        SmartDialog.showToast("快手 Cookie 已保存，可用于搜索和弹幕");
      }
      if (autoClose) {
        Get.back();
      }
    } catch (e) {
      Log.e("保存快手 Cookie 失败：$e", StackTrace.current);
      if (!silent) {
        SmartDialog.showToast("保存失败：$e");
      }
    } finally {
      checking.value = false;
    }
  }

  Future<_KuaishouCookieSnapshot> _readCookie() async {
    const expiryCookieNames = [
      "kuaishou.live.web_st",
      "kuaishou.server.web_st",
      "kuaishou.live.web_at",
      "passToken",
    ];
    final values = <String, String>{};
    DateTime? latestExpiresAt;
    for (final url in const [
      "https://live.kuaishou.com",
      "https://kuaishou.com",
      "https://www.kuaishou.com",
    ]) {
      final cookies = await cookieManager.getCookies(domain: Uri.parse(url));
      for (final item in cookies) {
        final name = item.name.trim();
        final value = item.value.trim();
        if (name.isNotEmpty && value.isNotEmpty) {
          values.putIfAbsent(name, () => value);
        }
        final expires = item.expires;
        if (expiryCookieNames.contains(name) && expires != null) {
          if (latestExpiresAt == null || expires.isAfter(latestExpiresAt)) {
            latestExpiresAt = expires;
          }
        }
      }
    }
    return _KuaishouCookieSnapshot(
      cookie: values.entries.map((e) => "${e.key}=${e.value}").join("; "),
      expiresAt: latestExpiresAt?.toLocal(),
    );
  }

  Future<String> _readKww() async {
    final result = await webViewController?.runJavaScriptReturningResult(
      'window.localStorage.getItem("kwfv1") || ""',
    );
    var value = result?.toString().trim() ?? '';
    // WebKitGTK 返回原始字符串；兼容带引号包裹的实现
    if (value.length >= 2 && value.startsWith('"') && value.endsWith('"')) {
      value = value.substring(1, value.length - 1);
    }
    return value == "null" ? '' : value;
  }

  String _readCookieValue(String cookie, String name) {
    for (final part in cookie.split(';')) {
      final item = part.trim();
      if (item.startsWith('$name=')) {
        return item.substring(name.length + 1).trim();
      }
    }
    return '';
  }
}

class _KuaishouCookieSnapshot {
  final String cookie;
  final DateTime? expiresAt;

  const _KuaishouCookieSnapshot({
    required this.cookie,
    required this.expiresAt,
  });
}

class KuaishouWebLoginPageLinux extends GetView<KuaishouWebLoginControllerLinux> {
  const KuaishouWebLoginPageLinux({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text("快手网页登录"),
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
              leading: Icon(Icons.cookie_outlined),
              title: Text("登录快手网页后点右上角保存；保存后的 Cookie 会用于快手搜索和弹幕。"),
            ),
          ),
          Obx(() {
            final error = controller.errorMessage.value;
            if (error.isEmpty) {
              return const SizedBox.shrink();
            }
            return Material(
              color: Theme.of(context).colorScheme.errorContainer,
              child: ListTile(
                leading: const Icon(Icons.error_outline),
                title: const Text("快手网页加载失败"),
                subtitle: Text("$error\n请重试；仍无法打开时返回并选择 Cookie 登录。"),
                trailing: TextButton(
                  onPressed: controller.reload,
                  child: const Text("重试"),
                ),
              ),
            );
          }),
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
