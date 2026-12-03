import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:media_kit/media_kit.dart';
import 'package:simple_live_app/app/controller/app_settings_controller.dart';
import 'package:simple_live_app/app/sites.dart';
import 'package:simple_live_app/modules/live_room/live_room_controller.dart';
import 'package:simple_live_app/modules/live_room/player/player_controls.dart';
import 'package:simple_live_app/widgets/scroll_wheel_shield.dart';

/// 关注列表滚轮与画面音量滚轮的作用域隔离。
///
/// 背景：`Scrollable` 只有在自己确实能滚动时才向 `PointerSignalResolver` 注册，
/// 所以列表到顶/到底、或指针落在标题栏等非滚动区时，滚轮会掉进画面层的音量
/// 监听。`ScrollWheelShield` 负责在这类情况下把事件吃掉。

class _Settings extends AppSettingsController {
  @override
  // ignore: must_call_super
  void onInit() {}

  @override
  void setPlayerVolume(double value) => playerVolume.value = value;
}

class _Player implements Player {
  final volumes = <double>[];

  @override
  Future<void> setVolume(double volume) async => volumes.add(volume);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Room extends LiveRoomController {
  _Room() : super(pSite: Sites.allSites['huya']!, pRoomId: '1');

  final testPlayer = _Player();

  @override
  Player get player => testPlayer;

  // 测试里不弹真实音量卡片。
  @override
  void showVolumeSlider(BuildContext targetContext) {}
}

void main() {
  late ScrollController listController;

  Widget harness(_Room room) {
    return MaterialApp(
      home: Scaffold(
        body: playerVolumeScrollArea(
          controller: room,
          child: Stack(
            children: [
              const Positioned.fill(
                child: ColoredBox(
                  key: ValueKey('video'),
                  color: Colors.black,
                ),
              ),
              // 模拟关注抽屉：整块面板（含标题栏、分类标签、列表）都被盾牌包住。
              Positioned(
                left: 0,
                top: 0,
                bottom: 0,
                width: 240,
                child: ScrollWheelShield(
                  child: Material(
                    child: ListView.builder(
                      controller: listController,
                      itemCount: 60,
                      itemBuilder: (_, index) => SizedBox(
                        height: 48,
                        child: Text('主播$index'),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void wheel(WidgetTester tester, Offset position, {double dy = -120}) {
    tester.binding.handlePointerEvent(
      PointerScrollEvent(
        position: position,
        scrollDelta: Offset(0, dy),
        kind: PointerDeviceKind.mouse,
      ),
    );
  }

  setUp(() {
    listController = ScrollController();
    Get.put<AppSettingsController>(_Settings());
    AppSettingsController.instance.playerVolume.value = 50;
  });

  tearDown(() => Get.reset());

  testWidgets('滚轮落在关注列表上只滚动列表，不改音量', (tester) async {
    final room = _Room();
    await tester.pumpWidget(harness(room));
    await tester.pump();

    // 向下滚：列表从顶部开始移动。
    wheel(tester, const Offset(120, 300), dy: 120);
    await tester.pump();

    expect(listController.offset, greaterThan(0));
    expect(AppSettingsController.instance.playerVolume.value, 50);
    expect(room.testPlayer.volumes, isEmpty);

    await tester.pumpWidget(const SizedBox());
    room.hideControlsTimer?.cancel();
  });

  testWidgets('列表已到顶继续上滚不再冒泡成音量调节', (tester) async {
    final room = _Room();
    await tester.pumpWidget(harness(room));
    await tester.pump();
    expect(listController.offset, 0);

    for (var i = 0; i < 3; i++) {
      wheel(tester, const Offset(120, 300));
      await tester.pump();
    }

    expect(listController.offset, 0);
    expect(AppSettingsController.instance.playerVolume.value, 50);
    expect(room.testPlayer.volumes, isEmpty);

    await tester.pumpWidget(const SizedBox());
    room.hideControlsTimer?.cancel();
  });

  testWidgets('面板外的画面区域滚轮仍按原作用域调音量', (tester) async {
    final room = _Room();
    await tester.pumpWidget(harness(room));
    await tester.pump();

    final video = tester.getRect(find.byKey(const ValueKey('video')));
    wheel(tester, Offset(video.right - 40, video.center.dy));
    await tester.pump();

    expect(AppSettingsController.instance.playerVolume.value, 55);
    expect(room.testPlayer.volumes, [55]);

    await tester.pumpWidget(const SizedBox());
    room.hideControlsTimer?.cancel();
  });

  test('音量卡片滚轮：一次 5%，到顶夹紧且真实下发到播放器', () {
    final room = _Room();
    AppSettingsController.instance.playerVolume.value = 98;

    room.nudgeVolumeByWheel(-1);
    expect(AppSettingsController.instance.playerVolume.value, 100);
    expect(room.testPlayer.volumes, [100]);

    room.nudgeVolumeByWheel(1);
    expect(AppSettingsController.instance.playerVolume.value, 95);
    expect(room.testPlayer.volumes, [100, 95]);
  });
}
