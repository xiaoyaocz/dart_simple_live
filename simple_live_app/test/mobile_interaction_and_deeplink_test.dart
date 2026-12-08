import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive/hive.dart';
import 'package:simple_live_app/app/constant.dart';
import 'package:simple_live_app/app/controller/app_settings_controller.dart';
import 'package:simple_live_app/models/db/follow_user.dart';
import 'package:simple_live_app/models/db/follow_user_tag.dart';
import 'package:simple_live_app/modules/follow_user/follow_user_controller.dart';
import 'package:simple_live_app/modules/follow_user/follow_user_page.dart';
import 'package:simple_live_app/modules/live_room/player/player_controls.dart';
import 'package:simple_live_app/services/follow_service.dart';
import 'package:simple_live_app/services/local_storage_service.dart';
import 'package:simple_live_app/services/mobile_deep_link_service.dart';

class _FollowService extends FollowService {
  @override
  // ignore: must_call_super
  void onInit() {}

  @override
  Future<void> loadData({bool updateStatus = true}) async {}
}

class _Settings extends AppSettingsController {
  @override
  // ignore: must_call_super
  void onInit() {}
}

class _MemoryStorage extends LocalStorageService {
  final Map<dynamic, dynamic> _values = <dynamic, dynamic>{};

  @override
  T getValue<T>(dynamic key, T defaultValue) =>
      _values.containsKey(key) ? _values[key] as T : defaultValue;

  @override
  Future<void> setValue<T>(dynamic key, T value) async {
    _values[key] = value;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('MobileDeepLinkService', () {
    test('extractSharedRoom 解析四大平台链接与中文分享文本', () {
      expect(
        MobileDeepLinkService.extractSharedRoom(
          '推荐一个直播间 https://live.bilibili.com/21452505?broadcast_type=0',
        ),
        const SharedRoomTarget(Constant.kBiliBili, '21452505'),
      );
      expect(
        MobileDeepLinkService.extractSharedRoom(
          '斗鱼房间：https://www.douyu.com/9999，速来看！',
        ),
        const SharedRoomTarget(Constant.kDouyu, '9999'),
      );
      expect(
        MobileDeepLinkService.extractSharedRoom(
          '虎牙 https://www.huya.com/chuhe)',
        ),
        const SharedRoomTarget(Constant.kHuya, 'chuhe'),
      );
      expect(
        MobileDeepLinkService.extractSharedRoom(
          '看直播来 https://live.douyin.com/123456！',
        ),
        const SharedRoomTarget(Constant.kDouyin, '123456'),
      );
      expect(
        MobileDeepLinkService.extractSharedRoom('普通分享文字不包含任何直播链接'),
        isNull,
      );
    });

    test('extractShortLinkUrl 识别 b23.tv 与 v.douyin.com 短链', () {
      expect(
        MobileDeepLinkService.extractShortLinkUrl('快来看 https://b23.tv/abc123！'),
        'https://b23.tv/abc123',
      );
      expect(
        MobileDeepLinkService.extractShortLinkUrl('抖音短链 https://v.douyin.com/iXYZ/。'),
        'https://v.douyin.com/iXYZ/',
      );
      expect(
        MobileDeepLinkService.extractShortLinkUrl('https://live.bilibili.com/1'),
        isNull,
      );
    });
  });

  group('PlayerGestureHud', () {
    testWidgets('区分纯提示胶囊与带 LinearProgressIndicator 的数值 HUD', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                PlayerGestureHud(
                  text: '画面：铺满',
                  icon: Icons.fit_screen_rounded,
                ),
                PlayerGestureHud(
                  text: '音量 65%',
                  icon: Icons.volume_up_rounded,
                  progress: 0.65,
                ),
              ],
            ),
          ),
        ),
      );

      expect(find.text('画面：铺满'), findsOneWidget);
      expect(find.text('音量 65%'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      final indicator = tester.widget<LinearProgressIndicator>(
        find.byType(LinearProgressIndicator),
      );
      expect(indicator.value, closeTo(0.65, 1e-6));
    });
  });

  group('FollowUserPage 移动端长按快捷菜单与横滑筛选兼容', () {
    late Directory directory;
    late FollowService service;
    late FollowUserController controller;

    setUp(() async {
      directory = await Directory.systemTemp.createTemp('follow-mobile-sheet-');
      Hive.init(directory.path);
      Get.put<LocalStorageService>(_MemoryStorage());
      Get.put<AppSettingsController>(_Settings());
      service = Get.put<FollowService>(_FollowService());
      service.followList.assignAll([
        FollowUser(
          id: 'huya_101',
          roomId: '101',
          siteId: 'huya',
          userName: '测试主播',
          face: '',
          addTime: DateTime(2026),
        )..liveStatus.value = 2,
      ]);
      service.followTagList.assignAll([
        FollowUserTag(id: 'all', tag: '全部', userId: []),
        FollowUserTag(id: 'live', tag: '直播中', userId: []),
        FollowUserTag(id: 'offline', tag: '未开播', userId: []),
      ]);
      service.filterData();
      controller = Get.put(FollowUserController());
      controller.updateTagList();
    });

    tearDown(() async {
      Get.reset();
      await Hive.close();
      await directory.delete(recursive: true);
    });

    testWidgets('Android 长按关注卡片弹出三项底部快捷操作且保留横滑切换筛选', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);

      await tester.binding.setSurfaceSize(const Size(400, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(const GetMaterialApp(home: FollowUserPage()));
      await tester.pumpAndSettle();

      await tester.longPress(find.textContaining('测试主播'));
      await tester.pumpAndSettle();

      expect(find.text('进入直播间'), findsOneWidget);
      expect(find.text('设置分组标签'), findsOneWidget);
      expect(find.text('取消关注'), findsOneWidget);

      await tester.tapAt(const Offset(10, 100));
      await tester.pumpAndSettle();

      await tester.drag(find.byType(CustomScrollView), const Offset(-160, 0));
      await tester.pumpAndSettle();
      expect(controller.filterMode.value.tag, '直播中');

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 2));
      debugDefaultTargetPlatformOverride = null;
    });
  });
}
