import 'package:get/get.dart';
import 'package:simple_live_core/simple_live_core.dart';
import 'package:simple_live_tv_app/app/constant.dart';
import 'package:simple_live_tv_app/app/sites.dart';
import 'package:simple_live_tv_app/services/local_storage_service.dart';

class HuyaAccountService extends GetxService {
  static HuyaAccountService get instance =>
      Get.find<HuyaAccountService>();

  String cookie = '';
  final hasCookie = false.obs;
  final cookieExpiresAtMs = 0.obs;

  DateTime? get cookieExpiresAt => cookieExpiresAtMs.value > 0
      ? DateTime.fromMillisecondsSinceEpoch(cookieExpiresAtMs.value)
      : null;

  @override
  void onInit() {
    cookie = LocalStorageService.instance.getValue(
      LocalStorageService.kHuyaCookie,
      '',
    );
    cookieExpiresAtMs.value = LocalStorageService.instance.getValue(
      LocalStorageService.kHuyaCookieExpiresAt,
      0,
    );
    hasCookie.value = cookie.isNotEmpty;
    setSite();
    super.onInit();
  }

  void setSite() {
    final site = Sites.allSites[Constant.kHuya]?.liveSite;
    if (site is HuyaSite) {
      site.setCustomCookie(cookie);
    }
  }

  void setCookie(String value, {DateTime? expiresAt}) {
    cookie = value.trim();
    cookieExpiresAtMs.value = expiresAt?.millisecondsSinceEpoch ?? 0;
    LocalStorageService.instance.setValue(
      LocalStorageService.kHuyaCookie,
      cookie,
    );
    LocalStorageService.instance.setValue(
      LocalStorageService.kHuyaCookieExpiresAt,
      cookieExpiresAtMs.value,
    );
    hasCookie.value = cookie.isNotEmpty;
    setSite();
  }

  void clearCookie() {
    cookie = '';
    cookieExpiresAtMs.value = 0;
    LocalStorageService.instance.setValue(
      LocalStorageService.kHuyaCookie,
      '',
    );
    LocalStorageService.instance.setValue(
      LocalStorageService.kHuyaCookieExpiresAt,
      0,
    );
    hasCookie.value = false;
    setSite();
  }
}
