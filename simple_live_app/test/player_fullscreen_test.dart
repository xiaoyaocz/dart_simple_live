import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:remixicon/remixicon.dart';
import 'package:simple_live_app/app/controller/app_settings_controller.dart';
import 'package:simple_live_app/app/sites.dart';
import 'package:simple_live_app/app/utils/listen_fourth_button.dart';
import 'package:simple_live_app/modules/live_room/live_room_controller.dart';
import 'package:simple_live_app/modules/live_room/live_room_page.dart';
import 'package:simple_live_app/modules/live_room/player/desktop_fullscreen_exit.dart';
import 'package:simple_live_app/modules/live_room/player/player_controller.dart';
import 'package:simple_live_app/modules/live_room/player/player_controls.dart';
import 'package:simple_live_app/modules/multi_view/multi_view_controller.dart';
import 'package:simple_live_app/routes/route_path.dart';
import 'package:simple_live_app/services/follow_service.dart';
import 'package:window_manager/window_manager.dart';

class _TestPlayer
    with
        PlayerMixin,
        PlayerStateMixin,
        PlayerDanmakuMixin,
        PlayerSystemMixin,
        PlayerGestureControlMixin {}

class _Settings extends AppSettingsController {
  @override
  // ignore: must_call_super
  void onInit() {}
}

class _Follows extends FollowService {
  @override
  // ignore: must_call_super
  void onInit() {}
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

class _LiveRoomControllerStub extends LiveRoomController {
  _LiveRoomControllerStub()
      : super(pSite: Sites.allSites['huya']!, pRoomId: '42');

  int resyncs = 0;

  @override
  // ignore: must_call_super
  void onInit() {}

  @override
  // ignore: must_call_super
  void onClose() {
    hideControlsTimer?.cancel();
  }

  @override
  void resetHideControlsTimer() {}

  @override
  void scheduleDanmakuResync() {
    resyncs++;
  }
}

class _TestLiveRoomPage extends LiveRoomPage {
  const _TestLiveRoomPage({super.roomTag});

  @override
  Widget buildMediaPlayer() => SizedBox.expand(
        child: Builder(
          builder: (context) => playerControls(_VideoState(context), controller),
        ),
      );

  @override
  List<Widget> buildAppbarActions(BuildContext context) => [];

  @override
  Widget buildUserProfile(BuildContext context) => const SizedBox(height: 48);

  @override
  Widget buildMessageArea() => const Expanded(
        child: ColoredBox(
          key: ValueKey('chat-sidebar'),
          color: Colors.black,
        ),
      );
}

class _MultiViewStub extends MultiViewController {
  int exitCalls = 0;

  @override
  // ignore: must_call_super
  void onInit() {}

  @override
  Future<void> exitFullScreen() async {
    exitCalls++;
    fullScreen.value = false;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('window_manager');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const chrome = MethodChannel('simple_live/window_chrome');
  void mockWindow(Future<Object?> Function(MethodCall)? handler) {
    messenger.setMockMethodCallHandler(channel, handler);
    if (Platform.isWindows) messenger.setMockMethodCallHandler(chrome, handler);
  }
  late List<String> calls;
  var maximized = false;
  var nativeFullscreen = false;

  setUp(() {
    Get.reset();
    calls = [];
    maximized = false;
    nativeFullscreen = false;
    mockWindow((call) async {
      calls.add(call.method);
      if (call.method == 'isFullScreen') return nativeFullscreen;
      if (call.method == 'setFullScreen') {
        nativeFullscreen = (call.arguments as Map)['isFullScreen'] as bool;
      }
      if (call.method == 'isMaximized') return maximized;
      if (call.method == 'unmaximize') maximized = false;
      if (call.method == 'maximize') maximized = true;
      return null;
    });
  });

  tearDown(() {
    Get.reset();
    mockWindow(null);
  });

  test('切换查询异常后释放锁，后续双击仍能切换', () async {
    var fail = true;
    mockWindow((call) async {
      if (call.method == 'isFullScreen') {
        if (fail) throw PlatformException(code: 'query-failed');
        return nativeFullscreen;
      }
      if (call.method == 'setFullScreen') {
        nativeFullscreen = (call.arguments as Map)['isFullScreen'] as bool;
      }
      return null;
    });
    final controller = _TestPlayer();
    await expectLater(
        controller.onDoubleTap(), throwsA(isA<PlatformException>()));
    fail = false;
    await controller.onDoubleTap();
    expect(nativeFullscreen, isTrue);
    await controller.onDoubleTap();
    expect(nativeFullscreen, isFalse);
  });

  test('查询尚未完成时连续双击不会交叉发出全屏请求', () async {
    final queried = Completer<void>();
    var requests = 0;
    mockWindow((call) async {
      if (call.method == 'isFullScreen') {
        await queried.future;
        return nativeFullscreen;
      }
      if (call.method == 'setFullScreen') {
        requests++;
        nativeFullscreen = (call.arguments as Map)['isFullScreen'] as bool;
      }
      return null;
    });
    final controller = _TestPlayer();
    final first = controller.onDoubleTap();
    await controller.onDoubleTap();
    await controller.onDoubleTap();
    queried.complete();
    await first;
    expect(requests, 1);
    expect(controller.fullScreenState.value, nativeFullscreen);
    await controller.onDoubleTap();
    expect(requests, 2);
    expect(nativeFullscreen, isFalse);
  });

  for (final native in [false, true]) {
    test('双击以实际窗口状态切换，纠正过期的 $native 全屏状态', () async {
      nativeFullscreen = native;
      final controller = _TestPlayer();
      controller.fullScreenState.value = !native;
      await controller.onDoubleTap();
      expect(nativeFullscreen, !native);
      expect(controller.fullScreenState.value, !native);
    });
  }

  test('恢复默认窗口尺寸失败后仍可重试', () async {
    var fail = true;
    var sizes = 0;
    maximized = true;
    nativeFullscreen = true;
    mockWindow((call) async {
      if (call.method == 'isFullScreen') return nativeFullscreen;
      if (call.method == 'setFullScreen') {
        nativeFullscreen = (call.arguments as Map)['isFullScreen'] as bool;
      }
      if (call.method == 'isMaximized') return maximized;
      if (call.method == 'unmaximize') maximized = false;
      if (call.method == 'setBounds') {
        sizes++;
        if (fail) throw PlatformException(code: 'resize-failed');
        expect((call.arguments as Map)['width'], 1280);
        expect((call.arguments as Map)['height'], 720);
      }
      return null;
    });
    final controller = _TestPlayer();
    await expectLater(controller.restoreDefaultWindowSize(),
        throwsA(isA<PlatformException>()));
    fail = false;
    await controller.restoreDefaultWindowSize();
    expect(sizes, 2);
    expect(maximized, isFalse);
    expect(nativeFullscreen, isFalse);
    expect(controller.fullScreenState.value, isFalse);
  });

  test('恢复尺寸期间重复双击不重复设置窗口，也不插入全屏', () async {
    final gate = Completer<void>();
    var resizes = 0;
    var fullscreenRequests = 0;
    mockWindow((call) async {
      if (call.method == 'isFullScreen') return false;
      if (call.method == 'isMaximized') return false;
      if (call.method == 'setFullScreen') fullscreenRequests++;
      if (call.method == 'setBounds') {
        resizes++;
        await gate.future;
      }
      return null;
    });
    final controller = _TestPlayer();
    final restoring = controller.restoreDefaultWindowSize();
    await Future<void>.delayed(Duration.zero);
    await controller.restoreDefaultWindowSize();
    await controller.onDoubleTap();
    expect(resizes, 1);
    expect(fullscreenRequests, 0);
    gate.complete();
    await restoring;
  });

  test('Windows 调整窗口尺寸前准备全屏布局', () async {
    final fullscreenComplete = Completer<void>();
    mockWindow((call) async {
      if (call.method == 'isMaximized') return false;
      if (call.method == 'isFullScreen') return nativeFullscreen;
      if (call.method == 'setFullScreen') {
        await fullscreenComplete.future;
        nativeFullscreen = (call.arguments as Map)['isFullScreen'] as bool;
      }
      return null;
    });
    final controller = _TestPlayer();

    final entering = controller.enterFullScreen();
    await Future<void>.delayed(Duration.zero);
    expect(controller.fullScreenState.value, isTrue);

    fullscreenComplete.complete();
    await entering;
    expect(controller.fullScreenState.value, isTrue);
  });

  test('Windows 调整窗口尺寸前准备原窗口布局', () async {
    final fullscreenComplete = Completer<void>();
    mockWindow((call) async {
      if (call.method == 'isFullScreen') return nativeFullscreen;
      if (call.method == 'setFullScreen') {
        await fullscreenComplete.future;
        nativeFullscreen = (call.arguments as Map)['isFullScreen'] as bool;
      }
      return null;
    });
    final controller = _TestPlayer();
    nativeFullscreen = true;
    controller.fullScreenState.value = true;

    final exiting = controller.exitFull();
    await Future<void>.delayed(Duration.zero);
    expect(controller.fullScreenState.value, isFalse);

    fullscreenComplete.complete();
    await exiting;
    expect(controller.fullScreenState.value, isFalse);
  });

  for (final entering in [true, false]) {
    test('Windows ${entering ? "进入" : "退出"}全屏失败时恢复布局并允许重试', () async {
      var fail = true;
      mockWindow((call) async {
        if (call.method == 'isMaximized') return false;
        if (call.method == 'isFullScreen') return nativeFullscreen;
        if (call.method == 'setFullScreen' && fail) {
          throw PlatformException(code: 'fullscreen-failed');
        }
        if (call.method == 'setFullScreen') {
          nativeFullscreen = (call.arguments as Map)['isFullScreen'] as bool;
        }
        return null;
      });
      final controller = _TestPlayer();
      controller.fullScreenState.value = !entering;
      nativeFullscreen = !entering;
      Future<void> toggle() =>
          entering ? controller.enterFullScreen() : controller.exitFull();

      await expectLater(toggle(), throwsA(isA<PlatformException>()));
      expect(controller.fullScreenState.value, !entering);
      fail = false;
      await toggle();
      expect(controller.fullScreenState.value, entering);
    });
  }

  testWidgets('普通全屏画面不拖动窗口，小窗仍能拖动', (tester) async {
    const content = SizedBox(key: ValueKey('player'));
    await tester.pumpWidget(MaterialApp(
      home: playerWindowDragArea(child: content, isSmallWindow: false),
    ));
    expect(find.byType(DragToMoveArea), findsNothing);

    await tester.pumpWidget(MaterialApp(
      home: playerWindowDragArea(child: content, isSmallWindow: true),
    ));
    expect(find.byType(DragToMoveArea), findsOneWidget);
  });

  test('最大化窗口直接往返全屏，不经过普通窗口或重复最大化', () async {
    maximized = true;
    final controller = _TestPlayer();

    await controller.enterFullScreen();
    expect(controller.fullScreenState.value, isTrue);
    expect(calls, ['isFullScreen', 'setFullScreen', 'isFullScreen']);
    expect(maximized, isTrue);

    calls.clear();
    await controller.exitFull();
    expect(controller.fullScreenState.value, isFalse);
    expect(calls, ['isFullScreen', 'setFullScreen', 'isFullScreen']);
    expect(maximized, isTrue);
  });

  test('普通窗口全屏退出后保持普通窗口', () async {
    final controller = _TestPlayer();

    await controller.enterFullScreen();
    expect(calls, ['isFullScreen', 'setFullScreen', 'isFullScreen']);

    calls.clear();
    await controller.exitFull();
    expect(calls, ['isFullScreen', 'setFullScreen', 'isFullScreen']);
  });

  for (final wasMaximized in [false, true]) {
    test('${wasMaximized ? "大屏" : "小屏"}双击进入再双击退出恢复原窗口状态', () async {
      maximized = wasMaximized;
      final controller = _TestPlayer();
      controller.onDoubleTap();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(controller.fullScreenState.value, isTrue);

      calls.clear();
      controller.onDoubleTap();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(controller.fullScreenState.value, isFalse);
      expect(calls, ['isFullScreen', 'setFullScreen', 'isFullScreen']);
      expect(maximized, wasMaximized);
    });
  }

  test('小窗退出恢复窗口，不走普通全屏退出', () async {
    final controller = _TestPlayer();
    controller.smallWindowState.value = true;
    controller.fullScreenState.value = true;

    await controller.exitFull();

    expect(controller.smallWindowState.value, isFalse);
    expect(controller.fullScreenState.value, isFalse);
    expect(controller.lockControlsState.value, isFalse);
    expect(calls, Platform.isWindows
        ? ['setAlwaysOnTop', 'setCompact']
        : ['setTitleBarStyle', 'setAlwaysOnTop']);
  });

  testWidgets('桌面端带参数直播间路由下，后侧键退出全屏与单击退出全屏状态、布局和窗口调用完全一致',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 800);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      debugDefaultTargetPlatformOverride = null;
    });

    Get.testMode = true;
    Get.put<AppSettingsController>(_Settings());
    Get.put<FollowService>(_Follows());

    await tester.pumpWidget(
      GetMaterialApp(
        initialRoute: RoutePath.kIndex,
        getPages: [
          GetPage(
            name: RoutePath.kIndex,
            page: () => const Scaffold(body: Text('首页')),
          ),
          GetPage(
            name: RoutePath.kLiveRoomDetail,
            page: () => _TestLiveRoomPage(roomTag: Get.parameters['instance']),
            binding: BindingsBuilder(() {
              Get.put<LiveRoomController>(
                _LiveRoomControllerStub(),
                tag: Get.parameters['instance'],
              );
            }),
          ),
        ],
        builder: (context, child) => RawGestureDetector(
          excludeFromSemantics: true,
          gestures: <Type, GestureRecognizerFactory>{
            FourthButtonTapGestureRecognizer:
                GestureRecognizerFactoryWithHandlers<
                    FourthButtonTapGestureRecognizer>(
              FourthButtonTapGestureRecognizer.new,
              (instance) {
                instance.onTap = () async {
                  if (await exitDesktopPlayerFullScreen()) return;
                  Get.back();
                };
              },
            ),
          },
          child: child!,
        ),
      ),
    );
    await tester.pumpAndSettle();

    Get.toNamed(
      RoutePath.kLiveRoomDetail,
      parameters: const {'roomId': '42', 'instance': '1'},
    );
    await tester.pumpAndSettle();

    expect(Get.currentRoute, startsWith('${RoutePath.kLiveRoomDetail}?'));
    final room =
        Get.find<LiveRoomController>(tag: '1') as _LiveRoomControllerStub;
    expect(find.byType(AppBar), findsOneWidget);
    expect(find.byKey(const ValueKey('chat-sidebar')), findsOneWidget);

    // 1. 单击进入全屏，再单击右下角退出全屏按钮
    room.showControlsState.value = true;
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Remix.fullscreen_line));
    await tester.pumpAndSettle();

    expect(room.fullScreenState.value, isTrue);
    expect(nativeFullscreen, isTrue);
    expect(find.byType(AppBar), findsNothing);
    expect(find.byKey(const ValueKey('chat-sidebar')), findsNothing);

    calls.clear();
    final resyncsBeforeClickExit = room.resyncs;
    room.showControlsState.value = true;
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Remix.fullscreen_exit_fill));
    await tester.pumpAndSettle();

    expect(room.fullScreenState.value, isFalse);
    expect(nativeFullscreen, isFalse);
    expect(room.followDrawerOpen.value, isFalse);
    expect(room.lockControlsState.value, isFalse);
    expect(find.byType(AppBar), findsOneWidget);
    expect(find.byKey(const ValueKey('chat-sidebar')), findsOneWidget);
    expect(find.byIcon(Remix.fullscreen_line), findsOneWidget);
    expect(Get.currentRoute, startsWith('${RoutePath.kLiveRoomDetail}?'));
    expect(room.resyncs, resyncsBeforeClickExit + 1);
    expect(calls, ['isFullScreen', 'setFullScreen', 'isFullScreen']);

    // 2. 再次进入全屏（含锁定与关注抽屉打开边界），使用鼠标后侧键退出全屏
    room.showControlsState.value = true;
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Remix.fullscreen_line));
    await tester.pumpAndSettle();
    room.followDrawerOpen.value = true;
    room.lockControlsState.value = true;
    await tester.pump(const Duration(milliseconds: 200));

    calls.clear();
    final resyncsBeforeBackExit = room.resyncs;
    await tester.tapAt(
      const Offset(200, 400),
      kind: PointerDeviceKind.mouse,
      buttons: kBackMouseButton,
    );
    await tester.pumpAndSettle();

    expect(room.fullScreenState.value, isFalse);
    expect(nativeFullscreen, isFalse);
    expect(room.followDrawerOpen.value, isFalse);
    expect(room.lockControlsState.value, isFalse);
    expect(find.byType(AppBar), findsOneWidget);
    expect(find.byKey(const ValueKey('chat-sidebar')), findsOneWidget);
    expect(find.byIcon(Remix.fullscreen_line), findsOneWidget);
    expect(Get.currentRoute, startsWith('${RoutePath.kLiveRoomDetail}?'));
    expect(room.resyncs, resyncsBeforeBackExit + 1);
    expect(calls, ['isFullScreen', 'setFullScreen', 'isFullScreen']);

    // 3. 退出全屏后再按后侧键，应正常返回上一页
    await tester.tapAt(
      const Offset(200, 400),
      kind: PointerDeviceKind.mouse,
      buttons: kBackMouseButton,
    );
    await tester.pumpAndSettle();
    expect(Get.currentRoute, RoutePath.kIndex);
    expect(find.text('首页'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    debugDefaultTargetPlatformOverride = null;
  });

  test('Get.parameters 缺失时也能从带参路由解析 instance 并完整退出全屏', () async {
    Get.put<LiveRoomController>(_LiveRoomControllerStub(), tag: '9');
    final room =
        Get.find<LiveRoomController>(tag: '9') as _LiveRoomControllerStub;
    nativeFullscreen = true;
    room.fullScreenState.value = true;
    room.lockControlsState.value = true;
    calls.clear();

    final handled = await exitDesktopPlayerFullScreen(
      isDesktop: true,
      hasPopupRoute: false,
      currentRoute: '/room/detail?roomId=42&instance=9',
      parameters: const {},
    );

    expect(handled, isTrue);
    expect(room.fullScreenState.value, isFalse);
    expect(room.lockControlsState.value, isFalse);
    expect(nativeFullscreen, isFalse);
    expect(room.resyncs, 1);
    expect(calls, ['isFullScreen', 'setFullScreen', 'isFullScreen']);
  });

  test('小窗模式下后侧键走 exitFull 退出小窗并重置锁定状态', () async {
    Get.put<LiveRoomController>(_LiveRoomControllerStub(), tag: '11');
    final room =
        Get.find<LiveRoomController>(tag: '11') as _LiveRoomControllerStub;
    room.smallWindowState.value = true;
    room.fullScreenState.value = true;
    room.lockControlsState.value = true;
    calls.clear();

    final handled = await exitDesktopPlayerFullScreen(
      isDesktop: true,
      hasPopupRoute: false,
      currentRoute: '/room/detail?roomId=42&instance=11',
      parameters: const {'instance': '11'},
    );

    expect(handled, isTrue);
    expect(room.smallWindowState.value, isFalse);
    expect(room.fullScreenState.value, isFalse);
    expect(room.lockControlsState.value, isFalse);
    expect(calls, Platform.isWindows
        ? ['setAlwaysOnTop', 'setCompact']
        : ['setTitleBarStyle', 'setAlwaysOnTop']);
  });

  test('全屏退出进行中再次触发后侧键不重复调用系统全屏且拦截返回', () async {
    final gate = Completer<void>();
    var setFullScreenCalls = 0;
    mockWindow((call) async {
      calls.add(call.method);
      if (call.method == 'isFullScreen') return nativeFullscreen;
      if (call.method == 'setFullScreen') {
        setFullScreenCalls++;
        await gate.future;
        nativeFullscreen = (call.arguments as Map)['isFullScreen'] as bool;
      }
      return null;
    });

    Get.put<LiveRoomController>(_LiveRoomControllerStub(), tag: '12');
    final room =
        Get.find<LiveRoomController>(tag: '12') as _LiveRoomControllerStub;
    nativeFullscreen = true;
    room.fullScreenState.value = true;

    final first = exitDesktopPlayerFullScreen(
      isDesktop: true,
      hasPopupRoute: false,
      currentRoute: '/room/detail?roomId=42&instance=12',
      parameters: const {'instance': '12'},
    );
    await Future<void>.delayed(Duration.zero);

    final second = await exitDesktopPlayerFullScreen(
      isDesktop: true,
      hasPopupRoute: false,
      currentRoute: '/room/detail?roomId=42&instance=12',
      parameters: const {'instance': '12'},
    );

    expect(second, isTrue);
    expect(setFullScreenCalls, 1);

    gate.complete();
    expect(await first, isTrue);
    expect(room.fullScreenState.value, isFalse);
    expect(nativeFullscreen, isFalse);
  });

  test('全屏上方存在系统弹窗时不直接退出原生全屏', () async {
    var setFullScreenCalled = false;
    final handled = await exitDesktopPlayerFullScreen(
      isDesktop: true,
      hasPopupRoute: true,
      currentRoute: '/room/detail?roomId=42&instance=13',
      parameters: const {'instance': '13'},
      isWindowFullScreen: () async => true,
      setWindowFullScreen: (_) async => setFullScreenCalled = true,
    );

    expect(handled, isFalse);
    expect(setFullScreenCalled, isFalse);
  });

  test('多画面带参路由通过 MultiViewController 统一退出全屏', () async {
    final multiView = Get.put<MultiViewController>(_MultiViewStub())
        as _MultiViewStub;
    multiView.fullScreen.value = true;

    final handled = await exitDesktopPlayerFullScreen(
      isDesktop: true,
      hasPopupRoute: false,
      currentRoute: '/multi_view?from=shortcut',
      parameters: const {},
      isWindowFullScreen: () async => true,
    );

    expect(handled, isTrue);
    expect(multiView.exitCalls, 1);
    expect(multiView.fullScreen.value, isFalse);
  });
}
