import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive/hive.dart';
import 'package:path/path.dart' as p;
import 'package:simple_live_app/app/controller/app_settings_controller.dart';
import 'package:simple_live_app/models/db/follow_user.dart';
import 'package:simple_live_app/models/db/follow_user_tag.dart';
import 'package:simple_live_app/services/db_service.dart';
import 'package:simple_live_app/services/follow_service.dart';
import 'package:simple_live_app/services/room_startup_cache.dart';
import 'package:simple_live_app/widgets/async_cached_network_image_provider.dart';
import 'package:simple_live_core/simple_live_core.dart';

class _TestSettings extends AppSettingsController {
  @override
  // ignore: must_call_super
  void onInit() {}
}

class _CountingSite extends HuyaSite {
  int detailCalls = 0;
  @override
  Future<LiveRoomDetail> getRoomDetail({required String roomId}) async {
    detailCalls++;
    return LiveRoomDetail(
      roomId: roomId,
      title: '测试直播间',
      cover: '',
      userName: '主播',
      userAvatar: '',
      online: 1,
      status: true,
      url: '',
    );
  }
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();

  test('磁盘图片缓存 LRU 按过期天数与总体积预算裁剪，支持统计与清理', () async {
    final dir = await Directory.systemTemp.createTemp('img-cache-lru-');
    addTearDown(() async {
      if (await dir.exists()) {
        await dir.delete(recursive: true);
      }
    });

    final now = DateTime(2026, 12, 4, 12, 0, 0);
    final expired = File(p.join(dir.path, 'img3_expired'));
    final oldest = File(p.join(dir.path, 'img3_oldest'));
    final newest = File(p.join(dir.path, 'img3_newest'));

    await expired.writeAsBytes(List<int>.filled(40, 1));
    await oldest.writeAsBytes(List<int>.filled(60, 2));
    await newest.writeAsBytes(List<int>.filled(60, 3));

    await expired.setLastModified(now.subtract(const Duration(days: 20)));
    await oldest.setLastModified(now.subtract(const Duration(days: 5)));
    await newest.setLastModified(now.subtract(const Duration(days: 1)));

    expect(await AsyncCachedNetworkImageProvider.computeDiskCacheSize(directory: dir), 160);

    await AsyncCachedNetworkImageProvider.pruneDiskCache(
      directory: dir,
      maxBytes: 80,
      maxAge: const Duration(days: 14),
      now: () => now,
    );

    expect(await expired.exists(), isFalse);
    expect(await oldest.exists(), isFalse);
    expect(await newest.exists(), isTrue);
    expect(await AsyncCachedNetworkImageProvider.computeDiskCacheSize(directory: dir), 60);

    final freed = await AsyncCachedNetworkImageProvider.clearDiskCache(directory: dir);
    expect(freed, 60);
    expect(await AsyncCachedNetworkImageProvider.computeDiskCacheSize(directory: dir), 0);
  });

  test('RoomStartupCache.clear() 丢弃已有预取并强制下次重拉', () async {
    final cache = RoomStartupCache();
    final site = _CountingSite();

    expect(cache.prefetch(site, '888'), isTrue);
    cache.clear();
    await cache.take(site, '888');
    expect(site.detailCalls, 2);
  });

  test('FollowService 后台在关闭开播通知时暂停轮询，启用开播通知时保持轮询', () async {
    final dir = await Directory.systemTemp.createTemp('follow-battery-');
    Hive.init(dir.path);
    if (!Hive.isAdapterRegistered(1)) {
      Hive.registerAdapter(FollowUserAdapter());
    }
    if (!Hive.isAdapterRegistered(3)) {
      Hive.registerAdapter(FollowUserTagAdapter());
    }
    final db = Get.put(DBService());
    db.followBox = await Hive.openBox<FollowUser>('follow');
    db.tagBox = await Hive.openBox<FollowUserTag>('tags');

    final settings = Get.put<AppSettingsController>(_TestSettings());
    settings.autoUpdateFollowEnable.value = true;
    settings.autoUpdateFollowDuration.value = 15;
    settings.liveNotificationEnable.value = false;

    final service = Get.put(FollowService());
    expect(service.updateTimer, isNotNull);

    binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    expect(service.updateTimer, isNull);

    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    expect(service.updateTimer, isNotNull);

    settings.liveNotificationEnable.value = true;
    binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    expect(service.updateTimer, isNotNull);

    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    service.onClose();
    Get.reset();
    await Hive.close();
    await dir.delete(recursive: true);
  });
}
