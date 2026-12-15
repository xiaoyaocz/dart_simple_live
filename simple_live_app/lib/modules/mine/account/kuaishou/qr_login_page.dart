import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:simple_live_app/app/app_style.dart';
import 'package:simple_live_app/modules/mine/account/kuaishou/qr_login_controller.dart';
import 'package:simple_live_app/widgets/mobile_page_insets.dart';

class KuaishouQRLoginPage extends GetView<KuaishouQRLoginController> {
  const KuaishouQRLoginPage({Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return MobilePageInsets(child: Builder(builder: _buildContent));
  }

  Widget _buildContent(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text("快手账号登录")),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Center(
            child: Obx(() {
              switch (controller.qrStatus.value) {
                case KuaishouQRStatus.loading:
                  return const CircularProgressIndicator();
                case KuaishouQRStatus.failed:
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text("二维码加载失败"),
                      TextButton(
                        onPressed: controller.loadQrCode,
                        child: const Text("重试"),
                      ),
                    ],
                  );
                case KuaishouQRStatus.expired:
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text("二维码已失效"),
                      TextButton(
                        onPressed: controller.loadQrCode,
                        child: const Text("刷新二维码"),
                      ),
                    ],
                  );
                case KuaishouQRStatus.unscanned:
                case KuaishouQRStatus.scanned:
                  final data = _decode(controller.qrImageData.value);
                  if (data == null) {
                    return const Text("二维码数据异常");
                  }
                  return Column(
                    children: [
                      ClipRRect(
                        borderRadius: AppStyle.radius12,
                        child: Image.memory(
                          data,
                          width: 220,
                          height: 220,
                          fit: BoxFit.contain,
                        ),
                      ),
                      AppStyle.vGap8,
                      Visibility(
                        visible:
                            controller.qrStatus.value == KuaishouQRStatus.scanned,
                        child: const Text("已扫描，请在快手APP内确认登录"),
                      ),
                    ],
                  );
              }
            }),
          ),
          const Padding(
            padding: AppStyle.edgeInsetsA24,
            child: Text(
              "请使用快手APP扫描二维码，并在APP内确认登录\n登录后自动换取直播 Cookie，无需定期手动更新\n二维码约 1 分钟未扫码会自动刷新\n介意设备/位置信息记录的话，可改用手动粘贴 Cookie",
              textAlign: TextAlign.center,
            ),
          ),
        ],
      ),
    );
  }

  Uint8List? _decode(String base64Str) {
    if (base64Str.isEmpty) {
      return null;
    }
    try {
      return base64Decode(base64Str);
    } catch (_) {
      return null;
    }
  }
}
