import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:simple_live_app/services/network_status_service.dart';
import 'package:simple_live_app/services/offline_snapshot_cache.dart';
import 'package:simple_live_app/services/playback_route_history.dart';
import 'package:simple_live_app/services/webdav_auto_sync_service.dart';
import 'package:simple_live_core/simple_live_core.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('OfflineSnapshotCache', () {
    test('保存并读取首页/分类快照，遵守 30 条上限与 24h TTL 过期策略', () async {
      final dir = await Directory.systemTemp.createTemp('offline-cache-');
      Hive.init(dir.path);
      addTearDown(() async {
        await Hive.close();
        if (await dir.exists()) {
          await dir.delete(recursive: true);
        }
      });

      var now = DateTime(2026, 12, 4, 12, 0, 0);
      final cache = OfflineSnapshotCache(
        now: () => now,
        ttl: const Duration(hours: 24),
        enabled: true,
      );
      final rooms = List.generate(
        35,
        (i) => LiveRoomItem(
          roomId: 'room-$i',
          title: '标题-$i',
          cover: 'https://example.com/$i.jpg',
          userName: '主播-$i',
          online: 100 + i,
        ),
      );
      await cache.saveHomeRooms('huya', rooms);
      final loaded = await cache.loadHomeRooms('huya');
      expect(loaded.length, OfflineSnapshotCache.maxHomeRoomsPerSite);
      expect(loaded.first.roomId, 'room-0');
      expect(loaded.last.roomId, 'room-29');

      await cache.saveCategories('huya', [
        LiveCategory(
          id: 'lol',
          name: '网游',
          children: [
            LiveSubCategory(
              id: '1',
              name: '英雄联盟',
              parentId: 'lol',
              pic: '',
            ),
          ],
        ),
      ]);
      final cats = await cache.loadCategories('huya');
      expect(cats.single.name, '网游');
      expect(cats.single.children.single.name, '英雄联盟');

      now = now.add(const Duration(hours: 25));
      expect(await cache.loadHomeRooms('huya'), isEmpty);
      expect(await cache.loadCategories('huya'), isEmpty);
    });
  });

  group('PlaybackRouteHistory', () {
    test('clearFailuresForSite 仅清理目标平台失效/卡顿惩罚，不影响其他平台', () {
      final history = PlaybackRouteHistory(now: () => DateTime(2026, 12, 4));
      const huyaBad = 'https://cdn-a.huya.com/live/1001.flv';
      const huyaGood = 'https://cdn-b.huya.com/live/1001.flv';
      const douyuBad = 'https://cdn-a.douyu.com/live/2001.flv';
      const douyuGood = 'https://cdn-b.douyu.com/live/2001.flv';

      history.success('huya', '原画', huyaBad, const Duration(milliseconds: 50));
      history.success('huya', '原画', huyaGood, const Duration(milliseconds: 120));
      history.failure('huya', '原画', huyaBad);

      history.success('douyu', '原画', douyuBad, const Duration(milliseconds: 50));
      history.success('douyu', '原画', douyuGood, const Duration(milliseconds: 120));
      history.failure('douyu', '原画', douyuBad);

      // blocked 状态下均选择较慢的备选节点
      expect(history.select('huya', '原画', [huyaBad, huyaGood]), 1);
      expect(history.select('douyu', '原画', [douyuBad, douyuGood]), 1);

      history.clearFailuresForSite('huya');

      // 虎牙恢复优选 0 号快速节点；斗鱼依然保持熔断避开 0 号节点
      expect(history.select('huya', '原画', [huyaBad, huyaGood]), 0);
      expect(history.select('douyu', '原画', [douyuBad, douyuGood]), 1);
    });
  });

  group('NetworkStatusService & WebDavAutoSyncService', () {
    test('NetworkStatusService 正确区分离线、恢复与 Wi-Fi/蜂窝切换事件', () async {
      final controller = StreamController<List<ConnectivityResult>>();
      final service = NetworkStatusService(
        connectivityStream: controller.stream,
        checkConnectivity: () async => [ConnectivityResult.wifi],
        debounceDuration: Duration.zero,
      );
      final events = <NetworkTransition>[];
      final sub = service.transitions.listen(events.add);

      await service.initialize();
      expect(service.isOffline.value, isFalse);
      expect(service.isWifi.value, isTrue);

      controller.add([ConnectivityResult.none]);
      await Future<void>.delayed(Duration.zero);
      expect(service.isOffline.value, isTrue);

      controller.add([ConnectivityResult.mobile]);
      await Future<void>.delayed(Duration.zero);
      expect(service.isOffline.value, isFalse);
      expect(service.isCellular.value, isTrue);

      controller.add([ConnectivityResult.wifi]);
      await Future<void>.delayed(Duration.zero);
      expect(service.isWifi.value, isTrue);

      expect(events, [
        NetworkTransition.lost,
        NetworkTransition.reconnected,
        NetworkTransition.switchedToWifi,
      ]);

      await sub.cancel();
      await controller.close();
      service.onClose();
    });

    test('WebDavAutoSyncService 离线/非 Wi-Fi 时暂存待传脏标记并允许门控校验', () async {
      var offline = true;
      var wifi = false;
      var wifiOnly = true;
      var pending = false;
      var uploadCount = 0;

      final service = WebDavAutoSyncService(
        debounceDuration: const Duration(milliseconds: 15),
        hasCredentialsOverride: () => true,
        autoSyncEnabledOverride: () => true,
        wifiOnlyOverride: () => wifiOnly,
        isOfflineOverride: () => offline,
        isWifiOverride: () => wifi,
        setPendingUploadOverride: (v) => pending = v,
        readPendingUploadOverride: () => pending,
        buildBackupBytesOverride: () async => [1, 2, 3],
        uploadOverride: (Uint8List _) async {
          uploadCount++;
        },
      );

      service.scheduleUpload();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(uploadCount, 0);
      expect(pending, isTrue);

      // 非 Wi-Fi 但仍开启仅 Wi-Fi 同步时不上传
      offline = false;
      service.scheduleUpload();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(uploadCount, 0);
      expect(pending, isTrue);

      // 接入 Wi-Fi 后允许上传并清除待传标记
      wifi = true;
      service.scheduleUpload();
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(uploadCount, 1);
      expect(pending, isFalse);

      service.onClose();
    });

    test('Platform environment sanity for temp cleanup', () {
      expect(Platform.operatingSystem, isNotEmpty);
    });
  });
}
