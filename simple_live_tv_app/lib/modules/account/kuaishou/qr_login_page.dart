import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:get/get.dart';
import 'package:simple_live_tv_app/app/app_focus_node.dart';
import 'package:simple_live_tv_app/app/app_style.dart';
import 'package:simple_live_tv_app/modules/account/kuaishou/qr_login_controller.dart';
import 'package:simple_live_tv_app/widgets/app_scaffold.dart';
import 'package:simple_live_tv_app/widgets/button/highlight_button.dart';

class KuaishouQRLoginPage extends GetView<KuaishouQRLoginController> {
  const KuaishouQRLoginPage({Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return AppScaffold(
      child: Column(
        children: [
          AppStyle.vGap32,
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              AppStyle.hGap48,
              HighlightButton(
                focusNode: AppFocusNode(),
                iconData: Icons.arrow_back,
                text: "返回",
                autofocus: true,
                onTap: () {
                  Get.back();
                },
              ),
              AppStyle.hGap32,
              Text(
                "登录快手账号",
                style: AppStyle.titleStyleWhite.copyWith(
                  fontSize: 36.w,
                  fontWeight: FontWeight.bold,
                ),
              ),
              AppStyle.hGap24,
              const Spacer(),
            ],
          ),
          AppStyle.vGap48,
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Center(
                  child: Obx(() {
                    switch (controller.qrStatus.value) {
                      case KuaishouQRStatus.loading:
                        return SizedBox(
                          width: 64.w,
                          height: 64.w,
                          child: CircularProgressIndicator(
                            strokeWidth: 8.w,
                            color: Colors.white,
                          ),
                        );
                      case KuaishouQRStatus.failed:
                        return Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              "二维码加载失败",
                              style: AppStyle.textStyleWhite,
                            ),
                            HighlightButton(
                              focusNode: AppFocusNode(),
                              iconData: Icons.refresh,
                              text: "重试",
                              onTap: controller.loadQrCode,
                            ),
                          ],
                        );
                      case KuaishouQRStatus.expired:
                        return Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              "二维码已失效",
                              style: AppStyle.textStyleWhite,
                            ),
                            HighlightButton(
                              focusNode: AppFocusNode(),
                              iconData: Icons.refresh,
                              text: "刷新",
                              onTap: controller.loadQrCode,
                            ),
                          ],
                        );
                      case KuaishouQRStatus.unscanned:
                      case KuaishouQRStatus.scanned:
                        final data = _decode(controller.qrImageData.value);
                        if (data == null) {
                          return Text(
                            "二维码数据异常",
                            style: AppStyle.textStyleWhite,
                          );
                        }
                        return Column(
                          children: [
                            ClipRRect(
                              borderRadius: AppStyle.radius12,
                              child: Image.memory(
                                data,
                                width: 360.w,
                                height: 360.w,
                                fit: BoxFit.contain,
                              ),
                            ),
                            AppStyle.vGap8,
                            Visibility(
                              visible: controller.qrStatus.value ==
                                  KuaishouQRStatus.scanned,
                              child: Text(
                                "已扫描，请在快手APP内确认登录",
                                style: AppStyle.textStyleWhite,
                              ),
                            ),
                          ],
                        );
                    }
                  }),
                ),
                Padding(
                  padding: AppStyle.edgeInsetsA24,
                  child: Text(
                    "请使用快手APP扫描二维码，并在APP内确认登录\n登录后自动换取直播 Cookie，无需定期手动更新\n二维码约 1 分钟未扫码会自动刷新\n介意设备/位置信息记录的话，可改用手动粘贴 Cookie",
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 32.w),
                  ),
                ),
              ],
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
