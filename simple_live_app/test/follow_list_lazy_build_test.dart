import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive/hive.dart';
import 'package:simple_live_app/app/controller/app_settings_controller.dart';
import 'package:simple_live_app/models/db/follow_user.dart';
import 'package:simple_live_app/modules/follow_user/follow_user_controller.dart';
import 'package:simple_live_app/modules/follow_user/follow_user_page.dart';
import 'package:simple_live_app/services/follow_service.dart';
import 'package:simple_live_app/services/local_storage_service.dart';
import 'package:simple_live_app/widgets/follow_user_item.dart';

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

/// 关注页的分组内容必须按行懒构建。
///
/// 之前每个分类都是一个 `Column` + `Wrap`，一次性把该分组的所有成员都建出来：
/// 关注量到几百上千时，等于同时发起几百个头像请求和几百次解码，主线程被拖住，
/// 内存和显存一起顶满，系统随后直接强杀进程（表现为卡死后闪退）。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('follow-lazy-');
    Hive.init(directory.path);
    final storage = LocalStorageService();
    await storage.init();
    Get.put<LocalStorageService>(storage);
    Get.put<AppSettingsController>(_Settings());
    final service = Get.put<FollowService>(_FollowService());
    FollowUser user(int index) {
      final item = FollowUser(
        id: 'huya_$index',
        roomId: '$index',
        siteId: 'huya',
        userName: '主播$index',
        face: '',
        addTime: DateTime(2026),
        categoryName: '大分组',
      );
      item.liveStatus.value = 2;
      return item;
    }

    service.followList.assignAll(List.generate(300, user));
    service.filterData();
  });

  tearDown(() async {
    Get.reset();
    await Hive.close();
    if (await directory.exists()) {
      await directory.delete(recursive: true);
    }
  });

  testWidgets('300 个关注不会一次性全部构建', (tester) async {
    await tester.binding.setSurfaceSize(const Size(700, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    Get.put(FollowUserController());
    await tester.pumpWidget(const GetMaterialApp(home: FollowUserPage()));    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));

    final built = tester.widgetList(find.byType(FollowUserItem)).length;
    expect(built, greaterThan(0));
    expect(
      built,
      lessThan(60),
      reason: '首屏只应构建可见的十几行，而不是整个 300 人分组（实际 $built）',
    );

    // 行数必须覆盖全部成员，懒构建不能把数据截断。
    final sliver = tester.widget<SliverList>(find.byType(SliverList));
    expect(sliver.delegate.estimatedChildCount, 200 + 100,
        reason: '300 个关注应该产生 300 行（每行 1 个，700 宽只够一列）');

    final controller = Get.find<FollowUserController>();
    for (var i = 0; i < 12; i++) {
      final position = controller.scrollController.position;
      if (position.pixels >= position.maxScrollExtent) break;
      controller.scrollController.jumpTo(position.maxScrollExtent);
      await tester.pump();
    }
    await tester.pump();

    final names = tester
        .widgetList<FollowUserItem>(find.byType(FollowUserItem))
        .map((e) => e.item.userName)
        .toList();
    expect(names, contains('主播298'), reason: '滚到底部应能看到末尾的项：$names');
    expect(
      tester.widgetList(find.byType(FollowUserItem)).length,
      lessThan(60),
      reason: '滚到任何位置都只保留一屏左右的行，缓存区不能无限膨胀',
    );

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });
}
