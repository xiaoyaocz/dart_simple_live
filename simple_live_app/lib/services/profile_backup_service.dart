import 'dart:convert';
import 'dart:io';

import 'package:get/get.dart';
import 'package:simple_live_app/app/constant.dart';
import 'package:simple_live_app/app/controller/app_settings_controller.dart';
import 'package:simple_live_app/app/event_bus.dart';
import 'package:simple_live_app/app/utils.dart';
import 'package:simple_live_app/services/bulk_data_import_service.dart';
import 'package:simple_live_app/services/bilibili_account_service.dart';
import 'package:simple_live_app/services/custom_category_service.dart';
import 'package:simple_live_app/services/db_service.dart';
import 'package:simple_live_app/services/douyin_account_service.dart';
import 'package:simple_live_app/services/douyu_account_service.dart';
import 'package:simple_live_app/models/db/iptv_favorite.dart';
import 'package:simple_live_app/models/db/iptv_playlist.dart';
import 'package:simple_live_app/services/follow_service.dart';
import 'package:simple_live_app/modules/iptv/channels/iptv_channels_controller.dart';
import 'package:simple_live_app/services/iptv_service.dart';
import 'package:simple_live_app/services/kuaishou_account_service.dart';
import 'package:simple_live_app/services/huya_account_service.dart';
import 'package:simple_live_app/services/live_subtitle_service.dart';
import 'package:simple_live_app/services/local_storage_service.dart';
import 'package:simple_live_core/simple_live_core.dart';

class ProfileBackupService extends GetxService {
  static ProfileBackupService get instance => Get.find<ProfileBackupService>();

  static const schema = "simple_live_profile";
  static const schemaVersion = 5;
  static const Set<int> _supportedSchemaVersions = {1, 2, 3, 4, 5};

  /// 各站点账号 Cookie 只随 accounts 字段导出/导入，
  /// 不再随 settings 通道迁移；旧版本配置包（schemaVersion<=4）
  /// 的 Cookie 存在 settings 里，导入时会做兜底恢复
  static const Set<String> _accountCookieSettings = {
    LocalStorageService.kBilibiliCookie,
    LocalStorageService.kDouyinCookie,
    LocalStorageService.kDouyuCookie,
    LocalStorageService.kKuaishouCookie,
    LocalStorageService.kKuaishouKww,
    LocalStorageService.kKuaishouCookieExpiresAt,
    LocalStorageService.kHuyaCookie,
    LocalStorageService.kHuyaCookieExpiresAt,
  };

  static const Set<String> _excludedSettings = {
    LocalStorageService.kFirstRun,
    LocalStorageService.kLastLiveRoom,
    LocalStorageService.kLastLiveRoomResumePending,
    LocalStorageService.kWebDAVUri,
    LocalStorageService.kWebDAVUser,
    LocalStorageService.kWebDAVPassword,
    LocalStorageService.kWebDAVLastUploadTime,
    LocalStorageService.kWebDAVLastRecoverTime,
    // 斗鱼匿名设备号是本设备身份，不随配置包/备份/恢复迁移：
    // 每台设备保持独立 did，避免多设备共用同一"设备"触发风控
    LocalStorageService.kDouyuDeviceId,
    LocalStorageService.kMobileTopExtraInset,
    LocalStorageService.kMobileBottomExtraInset,
    // 自定义分区由 customCategories 字段单独导出，支持按开关与合并策略同步
    LocalStorageService.kCustomCategories,
    ..._accountCookieSettings,
  };

  /// 只随本机、绝不随任何备份/同步通道迁移的键。
  /// WebDAV zip 等全量 settings 通道也必须过滤这些键（_excludedSettings
  /// 里还包含 WebDAV 凭据等允许随该通道迁移的键，不能混用）。
  static const Set<String> deviceLocalSettings = {
    LocalStorageService.kDouyuDeviceId,
    // 全屏方向依设备形态而定（手机/平板不同），不随同步迁移
    LocalStorageService.kPlayerFullscreenOrientation,
    LocalStorageService.kMobileTopExtraInset,
    LocalStorageService.kMobileBottomExtraInset,
  };

  /// 导出/上传前剔除本机专属键
  static Map<dynamic, dynamic> stripDeviceLocalSettings(
    Map<dynamic, dynamic> raw,
  ) {
    return {
      for (final entry in raw.entries)
        if (!deviceLocalSettings.contains(entry.key.toString()))
          entry.key: entry.value,
    };
  }

  /// 全量替换前快照本机专属键，恢复后写回，避免被备份覆盖
  static Map<dynamic, dynamic> deviceLocalSettingsSnapshot() {
    final box = LocalStorageService.instance.settingsBox;
    final result = <dynamic, dynamic>{};
    for (final key in box.keys) {
      if (deviceLocalSettings.contains(key.toString())) {
        result[key] = box.get(key);
      }
    }
    return result;
  }

  Map<String, dynamic> exportProfileMap({
    bool includeAccounts = false,
    Set<String>? accountSiteIds,
  }) {
    final shieldPayload = _exportShieldValues();
    final settingsPayload = _exportSettings();
    final followUsers = DBService.instance
        .getFollowList()
        .map((item) => item.toJson())
        .toList();
    final followUserTags = DBService.instance
        .getFollowTagList()
        .map((item) => item.toJson())
        .toList();
    final histories =
        DBService.instance.getHistores().map((item) => item.toJson()).toList();
    final iptvPlaylists = IptvService.instance
        .getPlaylists()
        .map((item) => item.toJson())
        .toList();
    final iptvFavorites = IptvService.instance
        .getFavorites()
        .map((item) => item.toJson())
        .toList();
    final customCategories = _exportCustomCategories();
    final accountsPayload = includeAccounts
        ? _exportAccounts(includeSiteIds: accountSiteIds)
        : <String, dynamic>{
            "items": <dynamic>[],
            "excluded": true,
          };
    return {
      "schema": schema,
      "schemaVersion": schemaVersion,
      "appVersion": Utils.packageInfo.version,
      "platform": Platform.operatingSystem,
      "exportedAt": DateTime.now().toIso8601String(),
      "settings": settingsPayload,
      "accounts": accountsPayload,
      "danmuShield": shieldPayload,
      "shieldPresets": _exportShieldPresets(),
      "followUsers": followUsers,
      "followUserTags": followUserTags,
      "histories": histories,
      "iptvPlaylists": iptvPlaylists,
      "iptvFavorites": iptvFavorites,
      "customCategories": customCategories,
      "summary": {
        "settingCount": settingsPayload.length,
        "keywordShieldCount": (shieldPayload["keywords"] as List).length,
        "userShieldCount": (shieldPayload["users"] as List).length,
        "followUserCount": followUsers.length,
        "followTagCount": followUserTags.length,
        "historyCount": histories.length,
        "iptvPlaylistCount": iptvPlaylists.length,
        "iptvFavoriteCount": iptvFavorites.length,
        "customCategoryCount": customCategories.length,
        "accountCount": (accountsPayload["items"] as List).length,
      },
    };
  }

  String exportProfileJson({
    bool includeAccounts = false,
    Set<String>? accountSiteIds,
  }) {
    return const JsonEncoder.withIndent("  ").convert(
      exportProfileMap(
        includeAccounts: includeAccounts,
        accountSiteIds: accountSiteIds,
      ),
    );
  }

  Future<ProfileImportSummary> importProfileJson(
    String content, {
    bool overwrite = false,
    ProfileImportOptions options = const ProfileImportOptions(),
    SyncProgressCallback? onProgress,
  }) async {
    onProgress?.call(const SyncProgress(stage: "解析配置包"));
    final decoded = jsonDecode(content);
    if (decoded is! Map) {
      throw const FormatException("不是 Simple Live 配置包");
    }
    final payload = decoded.cast<String, dynamic>();
    final schemaName = payload["schema"]?.toString() ?? "";
    final version = (payload["schemaVersion"] as num?)?.toInt() ?? 1;
    if (schemaName == schema || schemaName == "simple_live_profile") {
      if (!_supportedSchemaVersions.contains(version)) {
        throw const FormatException("暂不支持该配置包版本");
      }
      return importProfileMap(
        payload,
        overwrite: overwrite,
        options: options,
        onProgress: onProgress,
      );
    }
    if (payload["type"] == "simple_live") {
      return importLegacyProfileMap(
        payload,
        overwrite: overwrite,
        options: options,
        onProgress: onProgress,
      );
    }
    if (_looksLikeLegacyDataFile(payload)) {
      return importLegacyDataFileMap(
        payload,
        overwrite: overwrite,
        options: options,
        onProgress: onProgress,
      );
    }
    throw const FormatException("不是 Simple Live 配置包");
  }

  Future<ProfileImportSummary> importLegacyProfileMap(
    Map<String, dynamic> payload, {
    bool overwrite = false,
    ProfileImportOptions options = const ProfileImportOptions(),
    SyncProgressCallback? onProgress,
  }) async {
    final summary = ProfileImportSummary();
    if (options.settings) {
      onProgress?.call(const SyncProgress(stage: "导入设置"));
      await _importSettings(
        payload["config"],
        summary,
        overwrite,
        includeAccountCookies: options.accounts,
      );
    }
    if (options.shields) {
      await _importShields(
        {"raw": _legacyShieldValues(payload["shield"])},
        summary,
        overwrite,
        onProgress,
      );
    }

    if (options.settings || options.shields || options.shieldPresets) {
      AppSettingsController.instance.reloadFromStorage();
    }
    if (options.settings) {
      await LiveSubtitleService.instance.syncPreviewFromSettings();
    }
    EventBus.instance.emit(Constant.kUpdateFollow, 0);
    EventBus.instance.emit(Constant.kUpdateHistory, 0);
    return summary;
  }

  bool isSupportedProfileMap(dynamic payload) {
    if (payload is! Map) {
      return false;
    }
    final schemaName = payload["schema"]?.toString() ?? "";
    final version = (payload["schemaVersion"] as num?)?.toInt() ?? 1;
    return (schemaName == schema || schemaName == "simple_live_profile") &&
            _supportedSchemaVersions.contains(version) ||
        payload["type"] == "simple_live" ||
        _looksLikeLegacyDataFile(payload);
  }

  bool _looksLikeLegacyDataFile(dynamic payload) {
    if (payload is! Map) {
      return false;
    }
    if (payload["data"] is List) {
      return true;
    }
    const keys = {
      "followUsers",
      "follows",
      "favorites",
      "followUserTags",
      "tags",
      "histories",
      "history",
    };
    return keys.any((key) {
      final value = payload[key];
      return value is List || (value is Map && value["data"] is List);
    });
  }

  Future<ProfileImportSummary> importLegacyDataFileMap(
    Map<String, dynamic> payload, {
    bool overwrite = false,
    ProfileImportOptions options = const ProfileImportOptions(),
    SyncProgressCallback? onProgress,
  }) async {
    final summary = ProfileImportSummary();
    if (payload["data"] is List) {
      await _importLegacyDataList(
        payload["data"],
        summary,
        overwrite,
        options,
        onProgress,
      );
    } else {
      if (options.follows) {
        await _importFollowUsers(
            _readPayloadList(payload, [
              "followUsers",
              "follows",
              "favorites",
            ]),
            summary,
            overwrite,
            onProgress);
        await _importFollowTags(
            _readPayloadList(payload, [
              "followUserTags",
              "tags",
            ]),
            summary,
            overwrite,
            onProgress);
      }
      if (options.histories) {
        await _importHistories(
            _readPayloadList(payload, [
              "histories",
              "history",
            ]),
            summary,
            overwrite,
            onProgress);
      }
    }

    if (options.follows) {
      await FollowService.instance.loadData(updateStatus: false);
    }
    EventBus.instance.emit(Constant.kUpdateFollow, 0);
    EventBus.instance.emit(Constant.kUpdateHistory, 0);
    return summary;
  }

  List<String> _legacyShieldValues(dynamic rawShield) {
    if (rawShield is! Map) {
      return const [];
    }
    return rawShield.values
        .map((e) => e.toString().trim())
        .where((e) => e.isNotEmpty)
        .toSet()
        .toList()
      ..sort();
  }

  Future<ProfileImportSummary> importProfileMap(
    Map<String, dynamic> payload, {
    bool overwrite = false,
    ProfileImportOptions options = const ProfileImportOptions(),
    SyncProgressCallback? onProgress,
  }) async {
    final summary = ProfileImportSummary();
    if (options.settings) {
      onProgress?.call(const SyncProgress(stage: "导入设置"));
      await _importSettings(
        payload["settings"],
        summary,
        overwrite,
        includeAccountCookies: options.accounts,
      );
    }
    if (options.shields) {
      await _importShields(
        payload["danmuShield"],
        summary,
        overwrite,
        onProgress,
      );
    }
    if (options.accounts) {
      await _importAccounts(payload["accounts"]);
    }
    if (options.shieldPresets) {
      onProgress?.call(const SyncProgress(stage: "导入屏蔽预设"));
      await _importShieldPresets(
        payload["shieldPresets"],
        summary,
        overwrite,
      );
    }
    if (options.follows) {
      await _importFollowUsers(
          _readPayloadList(payload, [
            "followUsers",
            "follows",
            "favorites",
          ]),
          summary,
          overwrite,
          onProgress);
      await _importFollowTags(
          _readPayloadList(payload, [
            "followUserTags",
            "tags",
          ]),
          summary,
          overwrite,
          onProgress);
    }
    if (options.histories) {
      await _importHistories(
          _readPayloadList(payload, [
            "histories",
            "history",
          ]),
          summary,
          overwrite,
          onProgress);
    }
    if (options.follows) {
      await _importIptv(payload, summary, overwrite);
    }
    if (options.customCategories) {
      final hasExplicit = payload.containsKey("customCategories");
      final legacyRaw = payload["settings"] is Map
          ? (payload["settings"] as Map)[LocalStorageService.kCustomCategories]
          : null;
      if (hasExplicit || legacyRaw != null) {
        onProgress?.call(const SyncProgress(stage: "导入自定义分区"));
        await _importCustomCategories(
          hasExplicit ? payload["customCategories"] : legacyRaw,
          summary,
          overwrite,
        );
      }
    }

    if (options.settings || options.shields || options.shieldPresets) {
      AppSettingsController.instance.reloadFromStorage();
    }
    if (options.settings) {
      await LiveSubtitleService.instance.syncPreviewFromSettings();
    }
    if (options.follows) {
      await FollowService.instance.loadData(updateStatus: false);
      _refreshIptvPages();
    }
    EventBus.instance.emit(Constant.kUpdateFollow, 0);
    EventBus.instance.emit(Constant.kUpdateHistory, 0);
    return summary;
  }

  /// 导入后刷新已打开的 IPTV 页面，未打开则无需处理
  void _refreshIptvPages() {
    if (Get.isRegistered<IptvChannelsController>()) {
      Get.find<IptvChannelsController>().loadData();
    }
  }

  Map<String, dynamic> _exportSettings() {
    final result = <String, dynamic>{};
    for (final entry
        in LocalStorageService.instance.settingsBox.toMap().entries) {
      final key = entry.key.toString();
      if (_excludedSettings.contains(key)) {
        continue;
      }
      result[key] = _safeJsonValue(entry.value);
    }
    return result;
  }

  Map<String, dynamic> _exportAccounts({Set<String>? includeSiteIds}) {
    final items = <Map<String, dynamic>>[
      {
        "siteId": Constant.kBiliBili,
        "cookie": LocalStorageService.instance.getValue(
          LocalStorageService.kBilibiliCookie,
          "",
        ),
      },
      {
        "siteId": Constant.kDouyin,
        "cookie": LocalStorageService.instance.getValue(
          LocalStorageService.kDouyinCookie,
          "",
        ),
      },
      {
        "siteId": Constant.kDouyu,
        "cookie": LocalStorageService.instance.getValue(
          LocalStorageService.kDouyuCookie,
          "",
        ),
      },
      {
        "siteId": Constant.kKuaishou,
        "cookie": LocalStorageService.instance.getValue(
          LocalStorageService.kKuaishouCookie,
          "",
        ),
        "kww": LocalStorageService.instance.getValue(
          LocalStorageService.kKuaishouKww,
          "",
        ),
        "cookieExpiresAt": LocalStorageService.instance.getValue(
          LocalStorageService.kKuaishouCookieExpiresAt,
          0,
        ),
      },
      {
        "siteId": Constant.kHuya,
        "cookie": LocalStorageService.instance.getValue(
          LocalStorageService.kHuyaCookie,
          "",
        ),
        "cookieExpiresAt": LocalStorageService.instance.getValue(
          LocalStorageService.kHuyaCookieExpiresAt,
          0,
        ),
      },
    ];
    return {
      "items": includeSiteIds == null
          ? items
          : items
              .where((item) => includeSiteIds.contains(item["siteId"]))
              .toList(),
    };
  }

  Map<String, dynamic> _exportShieldValues() {
    final raw = LocalStorageService.instance.shieldBox.values
        .map((e) => e.toString().trim())
        .where((e) => e.isNotEmpty)
        .toList()
      ..sort();
    final keywords = AppSettingsControllerSafe.keywordValues()..sort();
    final userGroups = AppSettingsControllerSafe.userGroups();
    final users = userGroups.values.expand((e) => e).toSet().toList()..sort();
    return {
      "raw": raw,
      "keywords": keywords,
      "users": users,
      "userGroups": userGroups,
    };
  }

  List<Map<String, dynamic>> _exportShieldPresets() {
    final result = <Map<String, dynamic>>[];
    for (final entry
        in LocalStorageService.instance.shieldPresetBox.toMap().entries) {
      dynamic value = entry.value;
      try {
        value = jsonDecode(entry.value.toString());
      } catch (_) {}
      result.add({
        "name": entry.key.toString(),
        "value": _safeJsonValue(value),
      });
    }
    result.sort((a, b) => a["name"].toString().compareTo(b["name"].toString()));
    return result;
  }

  List<Map<String, dynamic>> _exportCustomCategories() {
    final list = Get.isRegistered<CustomCategoryService>()
        ? CustomCategoryService.instance.items.toList()
        : CustomCategoryService.decodeList(
            LocalStorageService.instance.getValue(
              LocalStorageService.kCustomCategories,
              '[]',
            ),
          );
    return list.map((item) => item.toJson()).toList();
  }

  Future<void> _importSettings(
    dynamic rawSettings,
    ProfileImportSummary summary,
    bool overwrite, {
    bool includeAccountCookies = false,
  }) async {
    if (rawSettings is! Map) {
      return;
    }
    if (overwrite) {
      await _clearImportableSettings();
    }
    final values = <dynamic, dynamic>{};
    final legacyAccountCookies = <String, dynamic>{};
    for (final entry in rawSettings.entries) {
      final key = entry.key.toString();
      if (_accountCookieSettings.contains(key)) {
        if (includeAccountCookies) {
          legacyAccountCookies[key] = entry.value;
        }
        continue;
      }
      if (_excludedSettings.contains(key)) {
        continue;
      }
      values[key] = entry.value;
    }
    await LocalStorageService.instance.settingsBox.putAll(values);
    summary.settings = values.length;
    if (includeAccountCookies) {
      await _applyLegacyAccountCookies(legacyAccountCookies);
    }
  }

  /// 兜底恢复旧版本配置包 settings 里的账号 Cookie
  Future<void> _applyLegacyAccountCookies(
    Map<String, dynamic> cookies,
  ) async {
    String cookieOf(String key) => cookies[key]?.toString() ?? "";
    int expiresAtOf(String key) {
      final raw = cookies[key];
      return raw is num
          ? raw.toInt()
          : int.tryParse(raw?.toString() ?? "") ?? 0;
    }

    if (cookies.containsKey(LocalStorageService.kBilibiliCookie)) {
      BiliBiliAccountService.instance
          .setCookie(cookieOf(LocalStorageService.kBilibiliCookie));
    }
    if (cookies.containsKey(LocalStorageService.kDouyinCookie)) {
      final douyin = cookieOf(LocalStorageService.kDouyinCookie);
      if (douyin.isEmpty) {
        DouyinAccountService.instance.clearCookie();
      } else {
        DouyinAccountService.instance.setCookie(douyin);
      }
    }
    if (cookies.containsKey(LocalStorageService.kDouyuCookie)) {
      DouyuAccountService.instance
          .setCookie(cookieOf(LocalStorageService.kDouyuCookie));
    }
    if (cookies.containsKey(LocalStorageService.kKuaishouCookie)) {
      final kuaishou = cookieOf(LocalStorageService.kKuaishouCookie);
      final kww = cookieOf(LocalStorageService.kKuaishouKww);
      final expiresAtMs =
          expiresAtOf(LocalStorageService.kKuaishouCookieExpiresAt);
      if (kuaishou.isEmpty) {
        KuaishouAccountService.instance.clearCookie();
      } else {
        KuaishouAccountService.instance.setCookie(
          kuaishou,
          kww: kww.isEmpty ? null : kww,
          expiresAt: expiresAtMs > 0
              ? DateTime.fromMillisecondsSinceEpoch(expiresAtMs)
              : null,
        );
      }
    }
    if (cookies.containsKey(LocalStorageService.kHuyaCookie)) {
      final huya = cookieOf(LocalStorageService.kHuyaCookie);
      final expiresAtMs = expiresAtOf(LocalStorageService.kHuyaCookieExpiresAt);
      if (huya.isEmpty) {
        HuyaAccountService.instance.clearCookie();
      } else {
        HuyaAccountService.instance.setCookie(
          huya,
          expiresAt: expiresAtMs > 0
              ? DateTime.fromMillisecondsSinceEpoch(expiresAtMs)
              : null,
        );
      }
    }
  }

  Future<void> _clearImportableSettings() async {
    final keys = LocalStorageService.instance.settingsBox.keys
        .where((key) => !_excludedSettings.contains(key.toString()))
        .toList();
    if (keys.isNotEmpty) {
      await LocalStorageService.instance.settingsBox.deleteAll(keys);
    }
  }

  Future<void> _importShields(
    dynamic rawShield,
    ProfileImportSummary summary,
    bool overwrite,
    SyncProgressCallback? onProgress,
  ) async {
    if (overwrite) {
      await AppSettingsControllerSafe.clearShieldValues();
    }
    if (rawShield is Map) {
      final rawValues = rawShield["raw"];
      if (rawValues is List && rawValues.isNotEmpty) {
        final result = await BulkDataImportService.importShieldValues(
          rawValues,
          overwrite: false,
          onProgress: onProgress,
        );
        summary.shields += result.imported;
        summary.skipped += result.skipped;
        return;
      }
      final keywords = rawShield["keywords"];
      if (keywords is List) {
        for (final keyword in keywords) {
          AppSettingsControllerSafe.addKeyword(keyword.toString());
          summary.shields++;
        }
      }
      final groups = rawShield["userGroups"];
      if (groups is Map) {
        for (final entry in groups.entries) {
          final users = entry.value;
          if (users is! List) {
            continue;
          }
          for (final user in users) {
            AppSettingsControllerSafe.addUser(
              user.toString(),
              siteId: entry.key.toString(),
            );
            summary.shields++;
          }
        }
      }
    }
  }

  Future<void> _importShieldPresets(
    dynamic rawPresets,
    ProfileImportSummary summary,
    bool overwrite,
  ) async {
    if (overwrite) {
      await LocalStorageService.instance.shieldPresetBox.clear();
    }
    if (rawPresets is! List) {
      return;
    }
    for (final item in rawPresets) {
      if (item is! Map) {
        continue;
      }
      final name = item["name"]?.toString().trim() ?? "";
      if (name.isEmpty) {
        continue;
      }
      final value = item["value"];
      await LocalStorageService.instance.shieldPresetBox.put(
        name,
        value is String ? value : jsonEncode(value),
      );
      summary.shieldPresets++;
    }
    AppSettingsControllerSafe.reloadShields();
  }

  Future<void> _importAccounts(dynamic rawAccounts) async {
    if (rawAccounts is! Map) {
      return;
    }
    final items = rawAccounts["items"];
    if (items is! List) {
      return;
    }
    for (final item in items) {
      if (item is! Map) {
        continue;
      }
      final siteId = item["siteId"]?.toString() ?? "";
      final cookie = item["cookie"]?.toString() ?? "";
      switch (siteId) {
        case Constant.kBiliBili:
          BiliBiliAccountService.instance.setCookie(cookie);
          break;
        case Constant.kDouyin:
          if (cookie.isEmpty) {
            DouyinAccountService.instance.clearCookie();
          } else {
            DouyinAccountService.instance.setCookie(cookie);
          }
          break;
        case Constant.kDouyu:
          DouyuAccountService.instance.setCookie(cookie);
          break;
        case Constant.kKuaishou:
          final kww = item["kww"]?.toString() ?? "";
          final expiresAtMs = (item["cookieExpiresAt"] as num?)?.toInt() ?? 0;
          if (cookie.isEmpty) {
            KuaishouAccountService.instance.clearCookie();
          } else {
            KuaishouAccountService.instance.setCookie(
              cookie,
              kww: kww.isEmpty ? null : kww,
              expiresAt: expiresAtMs > 0
                  ? DateTime.fromMillisecondsSinceEpoch(expiresAtMs)
                  : null,
            );
          }
          break;
        case Constant.kHuya:
          final expiresAtMs = (item["cookieExpiresAt"] as num?)?.toInt() ?? 0;
          if (cookie.isEmpty) {
            HuyaAccountService.instance.clearCookie();
          } else {
            HuyaAccountService.instance.setCookie(
              cookie,
              expiresAt: expiresAtMs > 0
                  ? DateTime.fromMillisecondsSinceEpoch(expiresAtMs)
                  : null,
            );
          }
          break;
      }
    }
  }

  Future<void> _importFollowUsers(
    dynamic rawUsers,
    ProfileImportSummary summary,
    bool overwrite,
    SyncProgressCallback? onProgress,
  ) async {
    final result = await BulkDataImportService.importFollowUsers(
      rawUsers,
      overwrite: overwrite,
      onProgress: onProgress,
    );
    summary.followUsers += result.imported;
    summary.skipped += result.skipped;
  }

  Future<void> _importFollowTags(
    dynamic rawTags,
    ProfileImportSummary summary,
    bool overwrite,
    SyncProgressCallback? onProgress,
  ) async {
    final result = await BulkDataImportService.importFollowTags(
      rawTags,
      overwrite: overwrite,
      onProgress: onProgress,
    );
    summary.followTags += result.imported;
    summary.skipped += result.skipped;
  }

  Future<void> _importHistories(
    dynamic rawHistories,
    ProfileImportSummary summary,
    bool overwrite,
    SyncProgressCallback? onProgress,
  ) async {
    final result = await BulkDataImportService.importHistories(
      rawHistories,
      overwrite: overwrite,
      onProgress: onProgress,
    );
    summary.histories += result.imported;
    summary.skipped += result.skipped;
  }

  /// 导入 IPTV 订阅源与收藏，覆盖模式先清空现有数据
  Future<void> _importIptv(
    Map<String, dynamic> payload,
    ProfileImportSummary summary,
    bool overwrite,
  ) async {
    final service = IptvService.instance;
    if (overwrite) {
      for (final playlist in service.getPlaylists()) {
        await service.deletePlaylist(playlist.id);
      }
      await service.favoriteBox.clear();
    }

    final rawPlaylists = payload["iptvPlaylists"];
    if (rawPlaylists is List) {
      for (final item in rawPlaylists) {
        if (item is! Map) continue;
        final playlist = IptvPlaylist.fromJson(item.cast<String, dynamic>());
        if (playlist.id.isEmpty) continue;
        await service.playlistBox.put(playlist.id, playlist);
        summary.iptvPlaylists++;
      }
    }

    final rawFavorites = payload["iptvFavorites"];
    if (rawFavorites is List) {
      for (final item in rawFavorites) {
        if (item is! Map) continue;
        final favorite = IptvFavorite.fromJson(item.cast<String, dynamic>());
        await service.favoriteBox.put(favorite.id, favorite);
        summary.iptvFavorites++;
      }
    }
  }

  Future<void> _importCustomCategories(
    dynamic rawCategories,
    ProfileImportSummary summary,
    bool overwrite,
  ) async {
    final service = Get.isRegistered<CustomCategoryService>()
        ? CustomCategoryService.instance
        : (CustomCategoryService()..onInit());
    summary.customCategories += await service.applySyncData(
      rawCategories,
      overwrite: overwrite,
    );
  }

  dynamic _readPayloadList(Map<String, dynamic> payload, List<String> keys) {
    for (final key in keys) {
      final value = payload[key];
      if (value is List) {
        return value;
      }
      if (value is Map && value["data"] is List) {
        return value["data"];
      }
    }
    return null;
  }

  Future<void> _importLegacyDataList(
    dynamic rawList,
    ProfileImportSummary summary,
    bool overwrite,
    ProfileImportOptions options,
    SyncProgressCallback? onProgress,
  ) async {
    if (rawList is! List || rawList.isEmpty) {
      return;
    }
    final firstMap = rawList.whereType<Map>().firstOrNull;
    if (firstMap != null) {
      if (firstMap.containsKey("userId") || firstMap.containsKey("tag")) {
        if (options.follows) {
          await _importFollowTags(rawList, summary, overwrite, onProgress);
        }
        return;
      }
      if (firstMap.containsKey("updateTime")) {
        if (options.histories) {
          await _importHistories(rawList, summary, overwrite, onProgress);
        }
        return;
      }
      if (firstMap.containsKey("roomId") || firstMap.containsKey("siteId")) {
        if (options.follows) {
          await _importFollowUsers(rawList, summary, overwrite, onProgress);
        }
        return;
      }
    }
    if (options.shields && rawList.every((item) => item is String)) {
      await _importShields({"raw": rawList}, summary, overwrite, onProgress);
    }
  }

  dynamic _safeJsonValue(dynamic value) {
    if (value == null || value is String || value is num || value is bool) {
      return value;
    }
    if (value is DateTime) {
      return value.toIso8601String();
    }
    if (value is Iterable) {
      return value.map(_safeJsonValue).toList();
    }
    if (value is Map) {
      return {
        for (final entry in value.entries)
          entry.key.toString(): _safeJsonValue(entry.value),
      };
    }
    return value.toString();
  }
}

class ProfileImportOptions {
  final bool settings;
  final bool shields;
  final bool shieldPresets;
  final bool follows;
  final bool histories;
  final bool customCategories;
  final bool accounts;

  const ProfileImportOptions({
    this.settings = true,
    this.shields = true,
    this.shieldPresets = true,
    this.follows = true,
    this.histories = true,
    this.customCategories = true,
    this.accounts = false,
  });
}

class ProfileImportSummary {
  int settings = 0;
  int shields = 0;
  int shieldPresets = 0;
  int followUsers = 0;
  int followTags = 0;
  int histories = 0;
  int iptvPlaylists = 0;
  int iptvFavorites = 0;
  int customCategories = 0;
  int skipped = 0;

  String get message {
    final base =
        "设置 $settings 项，屏蔽 $shields 项，预设 $shieldPresets 个，关注 $followUsers 个，标签 $followTags 个，历史 $histories 条，IPTV 源 $iptvPlaylists 个，IPTV 收藏 $iptvFavorites 个，自定义分区 $customCategories 个";
    return skipped > 0 ? "$base，跳过异常 $skipped 条" : base;
  }
}

class AppSettingsControllerSafe {
  static List<String> keywordValues() {
    return AppSettingsController.instance.shieldList.toList();
  }

  static Map<String, List<String>> userGroups() {
    return AppSettingsController.instance.getUserShieldGroupSnapshot();
  }

  static void importShieldValue(String value) {
    AppSettingsController.instance.importShieldValue(value);
  }

  static void addKeyword(String value) {
    AppSettingsController.instance.addShieldList(value);
  }

  static void addUser(String value, {String? siteId}) {
    AppSettingsController.instance.addUserShieldList(value, siteId: siteId);
  }

  static Future<void> clearShieldValues() {
    return AppSettingsController.instance.clearShieldList();
  }

  static void reloadShields() {
    AppSettingsController.instance.refreshShieldData();
  }
}
