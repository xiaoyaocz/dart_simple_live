import 'dart:async';

import 'package:dio/dio.dart' show DioException;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:simple_live_core/simple_live_core.dart';
import 'package:simple_live_tv_app/app/log.dart';
import 'package:simple_live_tv_app/services/huya_account_service.dart';

enum HuyaQRStatus {
  loading,
  unscanned,
  scanned,
  expired,
  failed,
}

/// 虎牙扫码登录：展示虎牙 UDB 下发的二维码图片（虎牙APP 扫码确认），
/// 轮询扫码与确认状态，确认后自动完成登录回调并保存 Cookie
class HuyaQRLoginController extends GetxController {
  final HuyaPassport _passport = HuyaPassport();
  bool _disposed = false;

  var qrImageData = "".obs;
  Rx<HuyaQRStatus> qrStatus = HuyaQRStatus.loading.obs;

  String _qrId = "";

  @override
  void onInit() {
    loadQrCode();
    super.onInit();
  }

  Future<void> loadQrCode() async {
    try {
      qrStatus.value = HuyaQRStatus.loading;
      final data = await _passport.startQr();
      if (_disposed) {
        return;
      }
      _qrId = data["qrId"] ?? "";
      qrImageData.value = data["imageData"] ?? "";
      qrStatus.value = HuyaQRStatus.unscanned;
      await _pollLoop();
    } catch (e) {
      if (_disposed) {
        return;
      }
      Log.logPrint(e);
      SmartDialog.showToast(e.toString());
      qrStatus.value = HuyaQRStatus.failed;
    }
  }

  Future<void> _pollLoop() async {
    while (!_disposed) {
      HuyaQrPollResult poll;
      try {
        poll = await _passport.pollQr(_qrId);
      } on DioException catch (e) {
        if (_disposed) {
          return;
        }
        Log.logPrint(e);
        qrStatus.value = HuyaQRStatus.failed;
        return;
      } catch (e) {
        if (_disposed) {
          return;
        }
        Log.logPrint(e);
        SmartDialog.showToast(e.toString());
        qrStatus.value = HuyaQRStatus.failed;
        return;
      }
      if (_disposed) {
        return;
      }
      switch (poll.status) {
        case HuyaQrStatus.waiting:
          qrStatus.value = HuyaQRStatus.unscanned;
          break;
        case HuyaQrStatus.scanned:
          if (qrStatus.value != HuyaQRStatus.scanned) {
            qrStatus.value = HuyaQRStatus.scanned;
          }
          break;
        case HuyaQrStatus.expired:
          qrStatus.value = HuyaQRStatus.expired;
          return;
        case HuyaQrStatus.success:
          await _applyCookie(poll.cookie);
          return;
        case HuyaQrStatus.error:
          if (poll.message.isNotEmpty) {
            SmartDialog.showToast(poll.message);
          }
          qrStatus.value = HuyaQRStatus.failed;
          return;
      }
      await Future.delayed(const Duration(milliseconds: 1500));
    }
  }

  Future<void> _applyCookie(String cookie) async {
    try {
      if (cookie.isEmpty) {
        throw Exception("虎牙登录回调未返回 Cookie");
      }
      HuyaAccountService.instance.setCookie(cookie);
      SmartDialog.showToast("虎牙账号登录成功");
      if (!_disposed) {
        Get.back();
      }
    } catch (e, stackTrace) {
      Log.e("虎牙扫码登录保存 Cookie 失败：$e", stackTrace);
      SmartDialog.showToast(e.toString());
      qrStatus.value = HuyaQRStatus.failed;
    }
  }

  @override
  void onClose() {
    _disposed = true;
    _passport.dispose();
    super.onClose();
  }
}