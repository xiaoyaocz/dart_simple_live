import 'dart:collection';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:get/get.dart';
import 'package:simple_live_app/modules/mine/account/douyin/web_login_controller.dart';
import 'package:simple_live_app/modules/mine/account/douyin/web_login_linux.dart';

class DouyinWebLoginPage extends StatelessWidget {
  const DouyinWebLoginPage({super.key});

  @override
  Widget build(BuildContext context) {
    // Linux 走 webview_all(WebKitGTK)，其余平台走 flutter_inappwebview
    if (Platform.isLinux) {
      return const DouyinWebLoginPageLinux();
    }
    return const InAppDouyinWebLoginPage();
  }
}

class InAppDouyinWebLoginPage extends GetView<DouyinWebLoginController> {
  const InAppDouyinWebLoginPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text("抖音网页登录"),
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
              title: Text("用抖音 App 扫码或验证码登录，登录成功后会自动保存，也可以点右上角保存。"),
            ),
          ),
          Expanded(
            child: InAppWebView(
              onWebViewCreated: controller.onWebViewCreated,
              onLoadStop: controller.onLoadStop,
              onProgressChanged: controller.onProgressChanged,
              // 移动端 WebView 默认按触屏设备处理，抖音会隐藏扫码登录；
              // 页面加载前注入桌面指纹，并以桌面宽度缩放展示
              initialUserScripts: (Platform.isAndroid || Platform.isIOS)
                  ? UnmodifiableListView([
                      UserScript(
                        source: DouyinWebLoginController
                            .desktopBrowserProfileScript,
                        injectionTime:
                            UserScriptInjectionTime.AT_DOCUMENT_START,
                      ),
                    ])
                  : null,
              initialSettings: InAppWebViewSettings(
                userAgent: controller.userAgent,
                useWideViewPort: Platform.isAndroid,
                loadWithOverviewMode: Platform.isAndroid,
                supportZoom: Platform.isAndroid,
                builtInZoomControls: Platform.isAndroid,
                displayZoomControls: false,
                // Windows 端 flutter_inappwebview 对 useShouldOverrideUrlLoading
                // （无回调时导航挂起）与 supportMultipleWindows/onCreateWindow
                // （触发 window.open 会挂死）实现不完整，仅移动端开启
                useShouldOverrideUrlLoading:
                    Platform.isAndroid || Platform.isIOS,
                javaScriptCanOpenWindowsAutomatically:
                    Platform.isAndroid || Platform.isIOS,
                supportMultipleWindows: Platform.isAndroid || Platform.isIOS,
              ),
              onCreateWindow: (Platform.isAndroid || Platform.isIOS)
                  ? (webController, createWindowAction) async {
                      final url = createWindowAction.request.url;
                      if (url != null) {
                        await webController
                            .loadUrl(urlRequest: URLRequest(url: url));
                      }
                      return false;
                    }
                  : null,
            ),
          ),
        ],
      ),
    );
  }
}
