import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:simple_live_app/app/constant.dart';
import 'package:simple_live_app/app/sites.dart';
import 'package:simple_live_app/modules/indexed/indexed_controller.dart';
import 'package:simple_live_app/modules/mine/parse/parse_controller.dart';
import 'package:simple_live_app/modules/search/search_room_url.dart';
import 'package:simple_live_app/routes/app_navigation.dart';
import 'package:simple_live_app/routes/route_path.dart';

class SharedRoomTarget {
  final String siteId;
  final String roomId;

  const SharedRoomTarget(this.siteId, this.roomId);

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is SharedRoomTarget &&
            other.siteId == siteId &&
            other.roomId == roomId;
  }

  @override
  int get hashCode => Object.hash(siteId, roomId);
}

/// 负责处理 Android 文本分享直达直播间与桌面长按快捷方式跳转。
class MobileDeepLinkService extends GetxService {
  static MobileDeepLinkService get instance =>
      Get.find<MobileDeepLinkService>();

  static const _channel = MethodChannel('simple_live/deep_link');
  static final RegExp _urlPattern =
      RegExp(r"https?://[A-Za-z0-9\-._~:/?#\[\]@!$&'()*+,;=%]+");
  static final RegExp _trailingPunctuation =
      RegExp(r'''[).,.;:!?"'\]\s]+$''');

  static const _supportedSites = <String>[
    Constant.kBiliBili,
    Constant.kDouyu,
    Constant.kHuya,
    Constant.kDouyin,
  ];

  bool _initialized = false;

  static SharedRoomTarget? extractSharedRoom(String rawText) {
    if (rawText.trim().isEmpty) return null;
    for (final match in _urlPattern.allMatches(rawText)) {
      final cleaned =
          match.group(0)?.replaceAll(_trailingPunctuation, '') ?? '';
      if (cleaned.isEmpty) continue;
      final uri = Uri.tryParse(cleaned);
      if (uri == null) continue;
      for (final siteId in _supportedSites) {
        final roomId = SearchRoomUrl.roomIdFor(siteId, uri);
        if (roomId != null && roomId.isNotEmpty) {
          return SharedRoomTarget(siteId, roomId);
        }
      }
    }
    return null;
  }

  static String? extractShortLinkUrl(String rawText) {
    if (rawText.trim().isEmpty) return null;
    for (final match in _urlPattern.allMatches(rawText)) {
      final cleaned =
          match.group(0)?.replaceAll(_trailingPunctuation, '') ?? '';
      final uri = Uri.tryParse(cleaned);
      if (uri == null) continue;
      final host = uri.host.toLowerCase();
      if (host == 'b23.tv' || host == 'v.douyin.com') {
        return cleaned;
      }
    }
    return null;
  }

  Future<void> initialize() async {
    if (_initialized) return;
    _initialized = true;
    if (!Platform.isAndroid || Platform.environment.containsKey('FLUTTER_TEST')) {
      return;
    }
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onAction' && call.arguments is Map) {
        await handleAction(call.arguments as Map<dynamic, dynamic>);
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        final initial =
            await _channel.invokeMethod<Map<dynamic, dynamic>>('getInitialAction');
        if (initial != null) {
          await handleAction(initial);
        }
      } on MissingPluginException {
        // Ignore in tests or unsupported runners.
      } catch (_) {}
    });
  }

  Future<void> handleAction(Map<dynamic, dynamic> payload) async {
    final type = payload['type']?.toString() ?? '';
    final value = payload['value']?.toString() ?? '';
    if (type.isEmpty || value.isEmpty) return;

    if (type == 'shortcut') {
      await _handleShortcut(value);
      return;
    }
    if (type == 'share') {
      await _handleShareText(value);
    }
  }

  Future<void> _handleShortcut(String action) async {
    switch (action) {
      case 'follow':
        if (Get.currentRoute != RoutePath.kIndex) {
          Get.until((route) => route.isFirst);
        }
        if (Get.isRegistered<IndexedController>()) {
          final indexed = Get.find<IndexedController>();
          final targetIndex =
              indexed.items.indexWhere((item) => item.index == 1);
          if (targetIndex >= 0) {
            indexed.setIndex(targetIndex);
          }
        }
        break;
      case 'search':
        if (Get.currentRoute != RoutePath.kSearch) {
          await Get.toNamed(RoutePath.kSearch);
        }
        break;
      case 'history':
        if (Get.currentRoute != RoutePath.kHistory) {
          await Get.toNamed(RoutePath.kHistory);
        }
        break;
    }
  }

  Future<void> _handleShareText(String text) async {
    final direct = extractSharedRoom(text);
    if (direct != null) {
      final site = Sites.allSites[direct.siteId];
      if (site != null) {
        await AppNavigator.toLiveRoomDetail(site: site, roomId: direct.roomId);
        return;
      }
    }

    final shortUrl = extractShortLinkUrl(text);
    if (shortUrl != null) {
      try {
        final parsed = await ParseController().parse(shortUrl);
        if (parsed.length >= 2) {
          final roomId = parsed[0]?.toString() ?? '';
          final site = parsed[1];
          if (roomId.isNotEmpty && site is Site) {
            await AppNavigator.toLiveRoomDetail(site: site, roomId: roomId);
            return;
          }
        }
      } catch (_) {}
    }

    try {
      SmartDialog.showToast('未识别到支持的直播间链接');
    } catch (_) {}
  }

  @override
  void onClose() {
    if (!kIsWeb &&
        Platform.isAndroid &&
        !Platform.environment.containsKey('FLUTTER_TEST')) {
      _channel.setMethodCallHandler(null);
    }
    super.onClose();
  }
}
