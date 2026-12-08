import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:simple_live_app/app/controller/app_settings_controller.dart';
import 'package:simple_live_app/app/sites.dart';
import 'package:simple_live_app/models/db/follow_user.dart';
import 'package:simple_live_app/models/db/follow_user_tag.dart';
import 'package:simple_live_app/modules/live_room/live_room_controller.dart';
import 'package:simple_live_app/modules/live_room/player/fullscreen_follow_panel.dart';
import 'package:simple_live_app/modules/live_room/player/player_controls.dart';
import 'package:simple_live_app/services/follow_service.dart';
import 'package:simple_live_app/widgets/follow_user_item.dart';

class _Settings extends AppSettingsController {
  @override
  // ignore: must_call_super
  void onInit() {}
}

class _Follows extends FollowService {
  @override
  // ignore: must_call_super
  void onInit() {}

  @override
  Future<void> loadData({bool updateStatus = true}) async {}
}

class _Stream implements PlayerStream {
  @override
  Stream<bool> get buffering => const Stream.empty();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Player implements Player {
  @override
  PlayerState get state => const PlayerState();
  @override
  PlayerStream get stream => _Stream();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _VideoController implements VideoController {
  @override
  Player get player => _Player();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _VideoState with Diagnosticable implements VideoState {
  _VideoState(this.context);
  @override
  final BuildContext context;
  @override
  Video get widget => Video(controller: _VideoController());
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Room extends LiveRoomController {
  _Room() : super(pSite: Sites.allSites['huya']!, pRoomId: 'lol1');

  @override
  // ignore: must_call_super
  void onInit() {}

  @override
  // ignore: must_call_super
  void onClose() {}
}

FollowUser _liveUser(String id, {String? startTime}) {
  return FollowUser(
    id: 'huya_$id',
    roomId: id,
    siteId: 'huya',
    userName: id,
    face: '',
    addTime: DateTime(2026),
    categoryName: '英雄联盟',
  )
    ..heat = 10
    ..liveStartTime = startTime
    ..liveStatus.value = 2;
}

/// 面板当前的横向滑入位移（最近的 Transform 祖先）。
double _panelSlideOffset(WidgetTester tester) {
  final transform = tester.widget<Transform>(
    find
        .ancestor(
          of: find.byType(FullscreenFollowPanel),
          matching: find.byType(Transform),
        )
        .first,
  );
  return transform.transform.getTranslation().x;
}

Future<_Room> _pumpOpenDrawer(
  WidgetTester tester, {
  double dpr = 1.5,
  Size size = const Size(1920, 1080),
  int usersCount = 9,
  int categoryCount = 1,
}) async {
  tester.view.devicePixelRatio = dpr;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final settings = Get.put<AppSettingsController>(_Settings());
  settings.siteSort.assignAll(['huya', 'douyin', 'bilibili', 'douyu']);
  final follows = Get.put<FollowService>(_Follows());
  final startTime = DateTime(2026, 12, 2, 9).millisecondsSinceEpoch ~/ 1000;
  final users = [
    for (var i = 0; i < usersCount; i++)
      _liveUser('lol$i', startTime: '$startTime')
        ..categoryName = '分类 ${i % categoryCount}',
  ];
  follows.followList.assignAll(users);
  follows.liveList.assignAll(users);
  follows.followTagList.assignAll(<FollowUserTag>[]);

  final room = _Room();
  room.fullScreenState.value = true;

  await tester.pumpWidget(GetMaterialApp(
    theme: ThemeData(brightness: Brightness.dark),
    navigatorObservers: [FlutterSmartDialog.observer],
    builder: FlutterSmartDialog.init(),
    home: Scaffold(
      body: Builder(
        builder: (context) => buildFullControls(_VideoState(context), room),
      ),
    ),
  ));
  await tester.pump();
  return room;
}

void main() {
  tearDown(Get.reset);

  testWidgets('大量分类时只挂载视口附近的主播卡片', (tester) async {
    final room = await _pumpOpenDrawer(
      tester,
      dpr: 1.25,
      size: const Size(2560, 1600),
      usersCount: 1600,
      categoryCount: 160,
    );
    final previous = debugOnRebuildDirtyWidget;
    var builtCards = 0;
    debugOnRebuildDirtyWidget = (element, _) {
      if (element.widget is FollowUserItem) builtCards++;
    };
    addTearDown(() => debugOnRebuildDirtyWidget = previous);
    final clock = Stopwatch()..start();
    room.openFollowDrawer();
    await tester.pump();
    final coldStartMs = clock.elapsedMicroseconds / 1000;
    final coldStartBuilds = builtCards;
    await tester.pumpAndSettle();
    final cards = find.byType(FollowUserItem).evaluate().length;
    debugPrint('Drawer first pump: ${coldStartMs}ms, '
        'card builds: $coldStartBuilds, mounted cards after opening: $cards');
    expect(cards, inInclusiveRange(1, 70));
    expect(coldStartBuilds, inInclusiveRange(1, 70));
  });

  testWidgets('大量分类时分类栏仅挂载视口附近的标签胶囊', (tester) async {
    final room = await _pumpOpenDrawer(
      tester,
      dpr: 1.25,
      size: const Size(2560, 1600),
      usersCount: 1600,
      categoryCount: 160,
    );
    room.openFollowDrawer();
    await tester.pump();
    await tester.pumpAndSettle();

    final chipTexts = find.descendant(
      of: find.byKey(const ValueKey('fs-category-filter-bar')),
      matching: find.byType(Text),
    );
    expect(chipTexts.evaluate().length, inInclusiveRange(2, 40));
  });

  testWidgets('打开与收回中途打断反向滑行无位置跳变且逐帧对齐设备像素', (tester) async {
    final room = await _pumpOpenDrawer(tester, dpr: 1.5);

    room.openFollowDrawer();
    await tester.pump();

    var previous = double.infinity;
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      final offset = _panelSlideOffset(tester).abs();
      final devicePixels = offset * 1.5;
      expect(
        (devicePixels - devicePixels.roundToDouble()).abs(),
        lessThan(1e-6),
      );
      expect(offset, lessThanOrEqualTo(previous));
      previous = offset;
    }
    expect(previous, greaterThan(0));

    room.closeFollowDrawer();
    await tester.pump();
    final reverseStart = _panelSlideOffset(tester).abs();
    expect((reverseStart - previous).abs(), lessThan(1.0));

    var closePrev = reverseStart;
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      final offset = _panelSlideOffset(tester).abs();
      final devicePixels = offset * 1.5;
      expect(
        (devicePixels - devicePixels.roundToDouble()).abs(),
        lessThan(1e-6),
      );
      expect(offset, greaterThanOrEqualTo(closePrev));
      closePrev = offset;
    }

    room.openFollowDrawer();
    await tester.pump();
    final reopenStart = _panelSlideOffset(tester).abs();
    expect((reopenStart - closePrev).abs(), lessThan(1.0));

    await tester.pumpAndSettle();
    expect(_panelSlideOffset(tester).abs(), 0);
    expect(find.byType(FullscreenFollowPanel), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('滑行过渡期间屏蔽数据源重建，动画落位后立即补刷最新状态', (tester) async {
    final room = await _pumpOpenDrawer(
      tester,
      dpr: 1.25,
      size: const Size(2560, 1600),
      usersCount: 120,
      categoryCount: 4,
    );
    final follows = Get.find<FollowService>();

    room.openFollowDrawer();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 32));

    final scrollDuringSlide =
        tester.widget<CustomScrollView>(find.byType(CustomScrollView));

    final previous = debugOnRebuildDirtyWidget;
    var midSlideBodyRebuilds = 0;
    debugOnRebuildDirtyWidget = (element, _) {
      if (element.widget is CustomScrollView) midSlideBodyRebuilds++;
    };
    addTearDown(() => debugOnRebuildDirtyWidget = previous);

    final extraUser = _liveUser('new_live_star')
      ..categoryName = '分类 0'
      ..heat = 999999;
    follows.followList.insert(0, extraUser);
    follows.liveList.insert(0, extraUser);

    await tester.pump(const Duration(milliseconds: 32));
    expect(midSlideBodyRebuilds, 0);
    expect(
      identical(
        tester.widget<CustomScrollView>(find.byType(CustomScrollView)),
        scrollDuringSlide,
      ),
      isTrue,
    );
    expect(find.widgetWithText(FollowUserItem, 'new_live_star'), findsNothing);

    await tester.pumpAndSettle();
    expect(find.widgetWithText(FollowUserItem, 'new_live_star'), findsOneWidget);
  });

  group('fullscreenFollowSlideOffset', () {
    test('起止位移精确：起点等于整段行程，终点归零', () {
      expect(
        fullscreenFollowSlideOffset(
            progress: 0, travel: 1093.2, devicePixelRatio: 1.5),
        closeTo(1093.2, 0.7),
        reason: '起点就是整段行程，只允许半个设备像素的取整误差',
      );
      expect(
        fullscreenFollowSlideOffset(progress: 1, travel: 1093.2, devicePixelRatio: 1.5),
        0,
      );
    });

    test('任意进度都对齐到设备像素，且单调不增', () {
      const travel = 1093.2;
      const dpr = 1.5;
      var previous = double.infinity;
      for (var step = 0; step <= 100; step++) {
        final offset = fullscreenFollowSlideOffset(
          progress: step / 100,
          travel: travel,
          devicePixelRatio: dpr,
        );
        final devicePixels = offset * dpr;
        expect((devicePixels - devicePixels.roundToDouble()).abs(),
            lessThan(1e-6),
            reason: '位移必须落在设备像素网格上，否则文字会重新栅格化');
        expect(offset, lessThanOrEqualTo(previous));
        previous = offset;
      }
      expect(previous, 0);
    });

    test('尾段不会残留亚像素爬行，一帧内直接落位', () {
      const travel = 1093.2;
      const dpr = 1.5;
      // easeOutCubic 的时间轴尾段：缓动后剩余位移都不到一个设备像素。
      double easedAt(double t) => Curves.easeOutCubic.transform(t);
      final a = fullscreenFollowSlideOffset(
          progress: easedAt(0.9), travel: travel, devicePixelRatio: dpr);
      final b = fullscreenFollowSlideOffset(
          progress: easedAt(0.99), travel: travel, devicePixelRatio: dpr);
      final c = fullscreenFollowSlideOffset(
          progress: easedAt(1.0), travel: travel, devicePixelRatio: dpr);
      expect(a, greaterThan(0));
      expect(b, 0);
      expect(c, 0);
      expect(b, lessThan(a), reason: '剩余不足半个设备像素时就该停住，不能逐帧往右挪');
    });

    test('异常的 devicePixelRatio 退回 1，不会算出无穷或负数', () {
      final offset = fullscreenFollowSlideOffset(
        progress: 0.5,
        travel: 900,
        devicePixelRatio: 0,
      );
      expect(offset, 450);
    });
  });

  testWidgets('滑入过程逐帧都落在设备像素上，结束后位移恒为零', (tester) async {
    final room = await _pumpOpenDrawer(tester, dpr: 1.5);

    room.openFollowDrawer();
    await tester.pump();

    final samples = <double>[];
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      final offset = _panelSlideOffset(tester);
      samples.add(offset.abs());
      final devicePixels = offset * 1.5;
      expect((devicePixels - devicePixels.roundToDouble()).abs(),
          lessThan(1e-6),
          reason: '第 $i 帧位移 $offset 未对齐设备像素');
    }
    expect(samples.first, greaterThan(0));
    expect(samples.last, 0, reason: '动画结束必须精确落位');
    for (var i = 1; i < samples.length; i++) {
      expect(samples[i], lessThanOrEqualTo(samples[i - 1]));
    }

    // 展开完成后连续 1 秒内不应再有任何位移（时间文本不会继续往右蹭）。
    await tester.pump(const Duration(milliseconds: 300));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      expect(_panelSlideOffset(tester).abs(), 0);
    }
  });

  testWidgets('展开完成后末项时间文本位置保持不变', (tester) async {
    final room = await _pumpOpenDrawer(tester);

    room.openFollowDrawer();
    await tester.pump();
    await tester.pumpAndSettle();

    final durationFinder = find.textContaining('开播了', findRichText: true);
    expect(durationFinder, findsWidgets);
    final first = tester.getRect(durationFinder.first);
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(seconds: 1));
      final rect = tester.getRect(durationFinder.first);
      expect(rect.left, first.left);
      expect(rect.top, first.top);
    }
  });

  testWidgets('打开后全屏关注抽屉内部不使用 LinearGradient 以避免桌面端滑行卡顿',
      (tester) async {
    final room = await _pumpOpenDrawer(tester);

    room.openFollowDrawer();
    await tester.pump();
    await tester.pumpAndSettle();

    final overlay = find.byType(FullscreenFollowDrawerOverlay);
    final hasLinearGradient = find
        .descendant(
          of: overlay,
          matching: find.byWidgetPredicate((widget) {
            if (widget is DecoratedBox) {
              final decoration = widget.decoration;
              return decoration is BoxDecoration &&
                  decoration.gradient is LinearGradient;
            }
            return false;
          }),
        )
        .evaluate()
        .isNotEmpty;
    expect(hasLinearGradient, isFalse);
  });
}
