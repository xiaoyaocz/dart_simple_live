import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart' show CancelToken, DioException;
import 'package:flutter/services.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:simple_live_app/app/log.dart';
import 'package:simple_live_app/services/kuaishou_account_service.dart';
import 'package:simple_live_core/simple_live_core.dart';

enum KuaishouQRStatus {
  loading,
  unscanned,
  scanned,
  expired,
  failed,
}

/// 快手扫码登录：展示快手 passport 下发的二维码图片（快手APP 扫码确认），
/// 长轮询扫码与确认状态，确认后用 qrToken 换取直播 Web 登录态 Cookie
class KuaishouQRLoginController extends GetxController {
  final KuaishouPassport _passport = KuaishouPassport();
  final CancelToken _cancelToken = CancelToken();
  bool _disposed = false;

  var qrImageData = "".obs;
  Rx<KuaishouQRStatus> qrStatus = KuaishouQRStatus.loading.obs;

  String _token = "";
  String _signature = "";

  @override
  void onInit() {
    loadQrCode();
    super.onInit();
  }

  Future<void> loadQrCode() async {
    try {
      qrStatus.value = KuaishouQRStatus.loading;
      final data = await _passport.startQr();
      if (_disposed) {
        return;
      }
      _token = data["qrLoginToken"].toString();
      _signature = data["qrLoginSignature"].toString();
      qrImageData.value = data["imageData"].toString();
      qrStatus.value = KuaishouQRStatus.unscanned;
      await _pollLoop();
    } catch (e) {
      if (_disposed) {
        return;
      }
      Log.logPrint(e);
      SmartDialog.showToast(e.toString());
      qrStatus.value = KuaishouQRStatus.failed;
    }
  }

  /// 扫码与确认均为长轮询，单次请求最长挂 60s 左右；
  /// 无人扫码返回 expired 视为本轮超时，重新生成二维码继续等待
  Future<void> _pollLoop() async {
    var scanned = false;
    while (!_disposed) {
      KuaishouQrPollResult poll;
      try {
        poll = scanned
            ? await _passport.waitAcceptResult(_token, _signature)
            : await _passport.pollScanResult(_token, _signature);
      } on DioException catch (e) {
        if (_disposed || _cancelToken.isCancelled) {
          return;
        }
        Log.logPrint(e);
        qrStatus.value = KuaishouQRStatus.failed;
        return;
      } catch (e) {
        if (_disposed) {
          return;
        }
        Log.logPrint(e);
        SmartDialog.showToast(e.toString());
        qrStatus.value = KuaishouQRStatus.failed;
        return;
      }
      if (_disposed) {
        return;
      }
      switch (poll.status) {
        case KuaishouQrStatus.scanned:
          qrStatus.value = KuaishouQRStatus.scanned;
          scanned = true;
          break;
        case KuaishouQrStatus.expired:
          // 扫码或确认阶段超时，刷新二维码重开一轮
          qrStatus.value = KuaishouQRStatus.expired;
          await loadQrCode();
          return;
        case KuaishouQrStatus.success:
          final cookie = await _passport.exchangeCallback(poll.qrToken);
          await _applyCookie(cookie);
          return;
        case KuaishouQrStatus.waiting:
          break;
        case KuaishouQrStatus.error:
          SmartDialog.showToast(poll.message);
          qrStatus.value = KuaishouQRStatus.failed;
          return;
      }
    }
  }

  Future<void> _applyCookie(String cookie) async {
    try {
      if (cookie.isEmpty) {
        throw Exception("快手登录回调未返回 Cookie");
      }
      KuaishouAccountService.instance.setCookie(cookie);
      SmartDialog.showToast("快手账号登录成功");
      if (!_disposed) {
        Get.back();
      }
    } catch (e, stackTrace) {
      Log.e("快手扫码登录保存 Cookie 失败：$e", stackTrace);
      SmartDialog.showToast(e.toString());
      qrStatus.value = KuaishouQRStatus.failed;
    }
  }

  Future<void> copyQrImage() async {
    if (qrImageData.value.isEmpty) {
      return;
    }
    await Clipboard.setData(ClipboardData(text: qrImageData.value));
    SmartDialog.showToast("已复制二维码图片数据");
  }

  @override
  void onClose() {
    _disposed = true;
    _cancelToken.cancel();
    _passport.dispose();
    super.onClose();
  }
}

/// base64 PNG 解码，供页面 Image.memory 使用
Uint8List decodeKuaishouQrImage(String base64Str) {
  return base64Decode(base64Str);
}
