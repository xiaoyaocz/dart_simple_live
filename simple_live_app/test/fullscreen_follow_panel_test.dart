import 'package:extended_image/extended_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
import 'package:simple_live_app/widgets/async_cached_network_image_provider.dart';
import 'package:simple_live_app/widgets/follow_user_item.dart';
import 'package:simple_live_app/widgets/net_image.dart';

class _Settings extends AppSettingsController {
  @override
  // ignore: must_call_super
  void onInit() {}
}

class _Follows extends FollowService {
  int loadCount = 0;

  @override
  // ignore: must_call_super
  void onInit() {}

  @override
  Future<void> loadData({bool updateStatus = true}) async {
    loadCount++;
  }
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
  final List<(Site, String)> resetRooms = [];

  @override
  // ignore: must_call_super
  void onInit() {}

  @override
  // ignore: must_call_super
  void onClose() {}

  @override
  void resetRoom(Site site, String roomId, {String initialCover = ''}) {
    resetRooms.add((site, roomId));
    rxSite.value = site;
    rxRoomId.value = roomId;
  }
}

FollowUser _user(
  String id,
  String site,
  String? category,
  int status, {
  int? heat,
  String? startTime,
}) {
  return FollowUser(
    id: '${site}_$id',
    roomId: id,
    siteId: site,
    userName: id,
    face: '',
    addTime: DateTime(2026),
    categoryName: category,
  )
    ..heat = heat
    ..liveStartTime = startTime
    ..liveStatus.value = status;
}

void _seedFollows(_Follows service) {
  final users = [
    _user('lol1', 'huya', '英雄联盟', 2, heat: 200),
    _user('lol2', 'huya', '英雄联盟', 2, heat: 100),
    _user('lol3', 'huya', '英雄联盟', 2, heat: 50),
    _user('val1', 'douyin', '无畏契约', 2, heat: 80),
    _user('other1', 'huya', null, 2, heat: 10),
    _user('off1', 'huya', '英雄联盟', 1),
  ];
  service.followList.assignAll(users);
  service.liveList.assignAll(users.where((u) => u.liveStatus.value == 2));
  service.notLiveList.assignAll(users.where((u) => u.liveStatus.value == 1));
  service.followTagList.assignAll([
    FollowUserTag(id: 'custom_1', tag: '常看', userId: ['douyin_val1']),
  ]);
}

Finder _filterPill(String label) => find.descendant(
      of: find.byKey(const ValueKey('fs-status-filter-bar')),
      matching: find.text(label),
    );

Finder _categoryChip(String label) => find.descendant(
      of: find.byKey(const ValueKey('fs-category-filter-bar')),
      matching: find.text(label),
    );

Finder _panelIcon(IconData icon) => find.descendant(
      of: find.byType(FullscreenFollowPanel),
      matching: find.byIcon(icon),
    );

void main() {
  setUp(() {
    final settings = Get.put<AppSettingsController>(_Settings());
    settings.siteSort.assignAll(['huya', 'douyin', 'bilibili', 'douyu']);
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    Get.reset();
  });

  test('computeFullscreenFollowLayout 按桌面与手机横竖屏比例自适应', () {
    final desktop2k = computeFullscreenFollowLayout(
      const Size(2048, 1280),
      EdgeInsets.zero,
      isMobile: false,
    );
    expect(desktop2k.panelWidth, 1140.0);
    expect(desktop2k.crossAxisCount, 3);
    expect(desktop2k.compactStyle.avatarSize, 44);

    final desktop1080 = computeFullscreenFollowLayout(
      const Size(1920, 1080),
      EdgeInsets.zero,
      isMobile: false,
    );
    expect(desktop1080.panelWidth, closeTo(1075.2, 0.01));
    expect(desktop1080.crossAxisCount, 3);
    expect(desktop1080.compactStyle.avatarSize, 44);

    final desktopLaptop125 = computeFullscreenFollowLayout(
      const Size(1536, 864),
      EdgeInsets.zero,
      isMobile: false,
    );
    expect(desktopLaptop125.panelWidth, closeTo(860.16, 0.01));
    expect(desktopLaptop125.crossAxisCount, 2);

    final desktop720 = computeFullscreenFollowLayout(
      const Size(1280, 720),
      EdgeInsets.zero,
      isMobile: false,
    );
    expect(desktop720.panelWidth, closeTo(716.8, 0.01));
    expect(desktop720.crossAxisCount, 2);

    final desktopNarrow = computeFullscreenFollowLayout(
      const Size(800, 600),
      EdgeInsets.zero,
      isMobile: false,
    );
    expect(desktopNarrow.panelWidth, 460.0);
    expect(desktopNarrow.crossAxisCount, 1);

    final mobileCutout = computeFullscreenFollowLayout(
      const Size(852, 393),
      const EdgeInsets.only(left: 47, right: 47),
      isMobile: true,
    );
    expect(mobileCutout.panelWidth, closeTo(394.16, 0.01));
    expect(mobileCutout.crossAxisCount, 2);
    expect(mobileCutout.compactStyle.avatarSize, 32);

    final mobileWide = computeFullscreenFollowLayout(
      const Size(800, 360),
      EdgeInsets.zero,
      isMobile: true,
    );
    expect(mobileWide.panelWidth, closeTo(416.0, 0.01));
    expect(mobileWide.crossAxisCount, 2);

    final mobileNarrow = computeFullscreenFollowLayout(
      const Size(640, 360),
      EdgeInsets.zero,
      isMobile: true,
    );
    expect(mobileNarrow.panelWidth, closeTo(332.8, 0.01));
    expect(mobileNarrow.crossAxisCount, 1);

    final mobileTablet = computeFullscreenFollowLayout(
      const Size(1024, 768),
      EdgeInsets.zero,
      isMobile: true,
    );
    expect(mobileTablet.panelWidth, 520.0);
    expect(mobileTablet.crossAxisCount, 2);

    final mobilePortrait = computeFullscreenFollowLayout(
      const Size(360, 780),
      EdgeInsets.zero,
      isMobile: true,
    );
    expect(mobilePortrait.panelWidth, 240.0);
  });

  testWidgets('桌面端全屏长按从右侧打开宽幅三列关注面板并支持分类直达、搜索与切房',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1920, 1080);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final follows = _Follows();
    Get.put<FollowService>(follows);
    _seedFollows(follows);
    final room = _Room();
    room.fullScreenState.value = true;
    room.showControlsState.value = false;

    await tester.pumpWidget(GetMaterialApp(
      theme: ThemeData(
        brightness: Brightness.dark,
        splashFactory: NoSplash.splashFactory,
      ),
      navigatorObservers: [FlutterSmartDialog.observer],
      builder: FlutterSmartDialog.init(),
      home: Scaffold(
        body: Builder(
          builder: (context) => buildFullControls(_VideoState(context), room),
        ),
      ),
    ));
    await tester.pump();

    await tester.longPressAt(tester.getCenter(find.byType(Scaffold)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    expect(find.byType(FullscreenFollowPanel), findsOneWidget);
    expect(find.byType(BackdropFilter), findsNothing);
    final panelRect = tester.getRect(find.byType(FullscreenFollowPanel));
    expect(panelRect.right, closeTo(1920.0, 0.5));
    expect(panelRect.width, closeTo(1075.2, 1.0));
    expect(_panelIcon(Icons.arrow_back), findsOneWidget);

    expect(find.text('关注列表'), findsOneWidget);
    expect(find.text('英雄联盟 3人'), findsOneWidget);
    expect(find.text('无畏契约 1人'), findsOneWidget);
    expect(find.text('其他 1人'), findsOneWidget);
    expect(find.textContaining('正在观看'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(FollowUserItem),
        matching: find.text('直播中'),
      ),
      findsNothing,
    );

    final card1 = tester.getRect(find.widgetWithText(FollowUserItem, 'lol1'));
    final card2 = tester.getRect(find.widgetWithText(FollowUserItem, 'lol2'));
    final card3 = tester.getRect(find.widgetWithText(FollowUserItem, 'lol3'));
    expect(card1.top, card2.top);
    expect(card2.top, card3.top);
    expect(card2.left, greaterThan(card1.right));
    expect(card3.left, greaterThan(card2.right));

    await tester.tap(_categoryChip('无畏契约 1'));
    await tester.pump();
    expect(find.text('无畏契约 1人'), findsOneWidget);
    expect(find.text('英雄联盟 3人'), findsNothing);

    await tester.tap(_categoryChip('全部分类'));
    await tester.pump();
    expect(find.text('英雄联盟 3人'), findsOneWidget);

    await tester.enterText(find.byKey(const ValueKey('fs-search-field')), 'val1');
    await tester.pump();
    expect(find.widgetWithText(FollowUserItem, 'val1'), findsOneWidget);
    expect(find.widgetWithText(FollowUserItem, 'lol1'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('fs-search-clear')));
    await tester.pump();
    expect(find.widgetWithText(FollowUserItem, 'lol1'), findsOneWidget);

    expect(_filterPill('直播中'), findsOneWidget);
    expect(_filterPill('全部'), findsNothing);
    expect(_filterPill('未开播'), findsNothing);
    expect(find.text('off1'), findsNothing);

    await tester.tap(_filterPill('常看'));
    await tester.pump();
    expect(find.text('无畏契约 1人'), findsOneWidget);
    expect(find.text('val1'), findsOneWidget);

    await tester.tap(_panelIcon(Icons.refresh));
    await tester.pump();
    expect(follows.loadCount, 1);

    await tester.tap(_filterPill('直播中'));
    await tester.pump();

    follows.followTagList.clear();
    await tester.pump();
    expect(find.byKey(const ValueKey('fs-status-filter-bar')), findsNothing);
    expect(find.text('直播中'), findsNothing);

    await tester.tap(find.widgetWithText(FollowUserItem, 'lol2'));
    await tester.pumpAndSettle();

    expect(find.byType(FullscreenFollowPanel), findsNothing);
    expect(room.resetRooms, [(Sites.allSites['huya']!, 'lol2')]);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    room.hideControlsTimer?.cancel();
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('手机端横屏全屏长按从左侧打开紧凑分类面板且无溢出', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(840, 380);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final follows = _Follows();
    Get.put<FollowService>(follows);
    _seedFollows(follows);
    final room = _Room();
    room.fullScreenState.value = true;
    room.showControlsState.value = false;

    await tester.pumpWidget(GetMaterialApp(
      theme: ThemeData(splashFactory: NoSplash.splashFactory),
      navigatorObservers: [FlutterSmartDialog.observer],
      builder: FlutterSmartDialog.init(),
      home: Scaffold(
        body: Builder(
          builder: (context) => buildFullControls(_VideoState(context), room),
        ),
      ),
    ));
    await tester.pump();

    await tester.longPressAt(tester.getCenter(find.byType(Scaffold)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    expect(find.byType(FullscreenFollowPanel), findsOneWidget);
    expect(find.byType(BackdropFilter), findsNothing);
    final panelRect = tester.getRect(find.byType(FullscreenFollowPanel));
    expect(panelRect.left, 0.0);
    expect(panelRect.width, closeTo(436.8, 1.0));

    expect(find.text('英雄联盟 3人'), findsOneWidget);
    final card1 = tester.getRect(find.widgetWithText(FollowUserItem, 'lol1'));
    final card2 = tester.getRect(find.widgetWithText(FollowUserItem, 'lol2'));
    expect(card1.top, card2.top);
    expect(card2.left, greaterThan(card1.right));
    expect(tester.takeException(), isNull);

    await tester.tap(_panelIcon(Icons.close));
    await tester.pumpAndSettle();
    expect(find.byType(FullscreenFollowPanel), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    room.hideControlsTimer?.cancel();
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('竖屏全屏关注弹窗也复用分类关注面板并支持切换主播', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 800);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final follows = _Follows();
    Get.put<FollowService>(follows);
    _seedFollows(follows);
    final room = _Room();
    room.isVertical.value = true;

    await tester.pumpWidget(GetMaterialApp(
      theme: ThemeData(splashFactory: NoSplash.splashFactory),
      home: Scaffold(
        body: TextButton(
          onPressed: room.showFollowUserSheet,
          child: const Text('打开竖屏关注'),
        ),
      ),
    ));
    await tester.tap(find.text('打开竖屏关注'));
    await tester.pumpAndSettle();

    expect(find.byType(FullscreenFollowPanel), findsOneWidget);
    expect(find.text('关注列表'), findsOneWidget);
    expect(find.text('英雄联盟 3人'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.widgetWithText(FollowUserItem, 'val1'));
    await tester.pumpAndSettle();
    expect(room.resetRooms, [(Sites.allSites['douyin']!, 'val1')]);

    await tester.pumpWidget(const SizedBox.shrink());
    room.hideControlsTimer?.cancel();
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('海量关注列表走 SliverGrid 懒加载虚拟化，打开与滚动无溢出且头像按显示宽度缩放',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1920, 1080);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final follows = _Follows();
    Get.put<FollowService>(follows);
    const categories = ['英雄联盟', '无畏契约', '我的世界', '角色扮演'];
    final users = [
      for (var i = 0; i < 120; i++)
        _user(
          'r$i',
          'huya',
          categories[i ~/ 30],
          2,
          heat: 1000 - i,
        ),
    ];
    follows.followList.assignAll(users);
    follows.liveList.assignAll(users);
    follows.notLiveList.clear();

    final room = _Room();
    room.fullScreenState.value = true;
    room.showControlsState.value = false;

    await tester.pumpWidget(GetMaterialApp(
      theme: ThemeData(
        brightness: Brightness.dark,
        splashFactory: NoSplash.splashFactory,
      ),
      navigatorObservers: [FlutterSmartDialog.observer],
      builder: FlutterSmartDialog.init(),
      home: Scaffold(
        body: Builder(
          builder: (context) => buildFullControls(_VideoState(context), room),
        ),
      ),
    ));
    await tester.pump();

    await tester.longPressAt(tester.getCenter(find.byType(Scaffold)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.byType(FullscreenFollowPanel), findsOneWidget);
    expect(find.byType(BackdropFilter), findsNothing);
    expect(find.byKey(const ValueKey('fs-status-filter-bar')), findsNothing);
    expect(find.text('直播中'), findsNothing);
    final mountedCards =
        tester.widgetList<FollowUserItem>(find.byType(FollowUserItem)).toList();
    expect(mountedCards.length, lessThan(80));
    expect(
      tester.widgetList<NetImage>(find.byType(NetImage)).every((n) => n.resizeToWidth),
      isTrue,
    );

    await tester.drag(find.byType(CustomScrollView), const Offset(0, -1600));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.widgetWithText(FollowUserItem, 'r60'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    room.hideControlsTimer?.cancel();
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('播放器内常驻浮层复用状态不压模态路由，再次打开清搜索回顶且 Esc 可关闭',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1920, 1080);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final follows = _Follows();
    Get.put<FollowService>(follows);
    final users = [
      for (var i = 0; i < 60; i++)
        _user('u$i', 'huya', '英雄联盟', 2, heat: 500 - i),
    ];
    follows.followList.assignAll(users);
    follows.liveList.assignAll(users);
    follows.notLiveList.clear();

    final room = _Room();
    room.fullScreenState.value = true;
    room.showControlsState.value = false;

    final pushedRoutes = <Route<dynamic>>[];
    final observer = _RecordingNavObserver(pushedRoutes);

    await tester.pumpWidget(GetMaterialApp(
      theme: ThemeData(
        brightness: Brightness.dark,
        splashFactory: NoSplash.splashFactory,
      ),
      navigatorObservers: [observer],
      home: Scaffold(
        body: Builder(
          builder: (context) => playerControls(_VideoState(context), room),
        ),
      ),
    ));
    await tester.pump();
    final initialRouteCount = pushedRoutes.length;

    await tester.longPressAt(tester.getCenter(find.byType(Scaffold)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.byType(FullscreenFollowPanel), findsOneWidget);
    expect(pushedRoutes.length, initialRouteCount);
    final firstState = tester.state(find.byType(FullscreenFollowPanel));

    await tester.drag(find.byType(CustomScrollView), const Offset(0, -1000));
    await tester.pump();
    final scrollable =
        tester.widget<CustomScrollView>(find.byType(CustomScrollView));
    expect(scrollable.controller!.offset, greaterThan(0));

    await tester.enterText(find.byKey(const ValueKey('fs-search-field')), 'u55');
    await tester.pump();
    expect(find.widgetWithText(FollowUserItem, 'u55'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(room.followDrawerOpen.value, isFalse);
    expect(find.byType(FullscreenFollowPanel), findsNothing);
    expect(find.byType(FullscreenFollowPanel, skipOffstage: false), findsOneWidget);

    await tester.longPressAt(tester.getCenter(find.byType(Scaffold)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.byType(FullscreenFollowPanel), findsOneWidget);
    expect(
      identical(tester.state(find.byType(FullscreenFollowPanel)), firstState),
      isTrue,
    );
    expect(find.widgetWithText(FollowUserItem, 'u0'), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byKey(const ValueKey('fs-search-field')))
          .controller!
          .text,
      isEmpty,
    );
    expect(scrollable.controller!.offset, 0.0);

    await tester.pumpWidget(const SizedBox.shrink());
    room.hideControlsTimer?.cancel();
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('主关注页与全屏抽屉使用完全一致的 128px 异步缓存 ImageProvider 共享内存',
      (tester) async {
    final user = FollowUser(
      id: 'huya_avatar1',
      roomId: 'avatar1',
      siteId: 'huya',
      userName: '头像测试主播',
      face: '//img.example.com/avatar.jpg',
      addTime: DateTime(2026),
    )..liveStatus.value = 2;

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Column(
          children: [
            FollowUserItem(item: user),
            FollowUserItem(
              item: user,
              compactStyle: computeFullscreenFollowLayout(
                const Size(1920, 1080),
                EdgeInsets.zero,
                isMobile: false,
              ).compactStyle.copyWith(glassSurface: true),
            ),
          ],
        ),
      ),
    ));
    await tester.pump();

    // 自建磁盘缓存分支渲染的是轻量 Image（而不是 ExtendedImage）。
    final images = tester
        .widgetList<Image>(find.byType(Image))
        .where((widget) => widget.image is ExtendedResizeImage)
        .toList();
    expect(images.length, 2);
    final resized0 = images[0].image as ExtendedResizeImage;
    expect(resized0.width, kFollowAvatarCacheWidth);
    expect(resized0.imageProvider, isA<AsyncCachedNetworkImageProvider>());
    expect(images[0].image, images[1].image,
        reason: '主列表与全屏抽屉必须命中同一个 ImageProvider，共享 ImageCache');

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('父级每秒重建不触发已挂载关注面板重排，单个状态变化也不重建整表',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1920, 1080);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final follows = _Follows();
    Get.put<FollowService>(follows);
    final users = [
      for (var i = 0; i < 40; i++)
        _user('p$i', 'huya', '英雄联盟', 2, heat: 400 - i),
    ];
    follows.followList.assignAll(users);
    follows.liveList.assignAll(users);
    follows.notLiveList.clear();

    final room = _Room();
    final parentTick = ValueNotifier<int>(0);

    await tester.pumpWidget(GetMaterialApp(
      theme: ThemeData(
        brightness: Brightness.dark,
        splashFactory: NoSplash.splashFactory,
      ),
      home: Scaffold(
        body: Stack(
          children: [
            ValueListenableBuilder<int>(
              valueListenable: parentTick,
              builder: (_, __, ___) =>
                  FullscreenFollowDrawerOverlay(controller: room),
            ),
          ],
        ),
      ),
    ));
    await tester.pump();

    room.openFollowDrawer();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    final scrollBefore =
        tester.widget<CustomScrollView>(find.byType(CustomScrollView));

    // 播放器控件因计时/显隐重建时，常驻面板应复用同一子树。
    parentTick.value++;
    await tester.pump();
    expect(
      identical(
        tester.widget<CustomScrollView>(find.byType(CustomScrollView)),
        scrollBefore,
      ),
      isTrue,
    );

    // 单个主播状态变化交给卡片自己的 Obx；分组计数走 liveList 快照，
    // 不应重建整棵列表。
    users.first.liveStatus.value = 1;
    await tester.pump();
    expect(
      identical(
        tester.widget<CustomScrollView>(find.byType(CustomScrollView)),
        scrollBefore,
      ),
      isTrue,
    );

    await tester.pumpWidget(const SizedBox.shrink());
    room.hideControlsTimer?.cancel();
    debugDefaultTargetPlatformOverride = null;
  });
}

class _RecordingNavObserver extends NavigatorObserver {
  _RecordingNavObserver(this.pushed);
  final List<Route<dynamic>> pushed;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    pushed.add(route);
  }
}
