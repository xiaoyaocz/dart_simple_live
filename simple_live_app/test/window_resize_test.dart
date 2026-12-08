import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:simple_live_app/app/app_style.dart';
import 'package:simple_live_app/app/controller/app_settings_controller.dart';
import 'package:simple_live_app/app/sites.dart';
import 'package:simple_live_app/modules/live_room/live_room_controller.dart';
import 'package:simple_live_app/modules/live_room/live_room_page.dart';
import 'package:simple_live_app/services/window_appearance_controller.dart';
import 'package:simple_live_app/widgets/live_message_content.dart';
import 'package:simple_live_app/widgets/mobile_material_background.dart';
import 'package:simple_live_core/simple_live_core.dart';

class _Settings extends AppSettingsController {
  // 测试不初始化持久化设置。
  @override
  // ignore: must_call_super
  void onInit() {}
}

class _Room extends LiveRoomController {
  _Room() : super(pSite: Sites.allSites['huya']!, pRoomId: '1');
  int scrolls = 0;
  @override
  void chatScrollToBottom() => scrolls++;
}

class _PaintCounter extends CustomPainter {
  _PaintCounter(this.count, Listenable repaint) : super(repaint: repaint);
  final VoidCallback count;
  @override
  void paint(Canvas canvas, Size size) {
    count();
    canvas.drawRect(Offset.zero & size, Paint()..color = Colors.black);
  }

  @override
  bool shouldRepaint(_PaintCounter oldDelegate) => false;
}

// 仅用于记录测试期间的构造和重绘次数。
// ignore: must_be_immutable
class _Page extends LiveRoomPage {
  _Page(this.room);
  final _Room room;
  final videoTick = ValueNotifier(0);
  final chatTick = ValueNotifier(0);
  int videoBuilds = 0;
  int chatBuilds = 0;
  int videoPaints = 0;
  int chatPaints = 0;
  @override
  LiveRoomController get controller => room;
  @override
  List<Widget> buildAppbarActions(BuildContext context) => [];
  @override
  Widget buildUserProfile(BuildContext context) => const SizedBox(height: 60);
  @override
  Widget buildBottomActions(BuildContext context) => const SizedBox(height: 48);
  @override
  Widget buildMediaPlayer() {
    videoBuilds++;
    return CustomPaint(
      key: const ValueKey('video'),
      painter: _PaintCounter(() => videoPaints++, videoTick),
      child: const SizedBox.expand(),
    );
  }

  @override
  Widget buildMessageArea() {
    chatBuilds++;
    return Expanded(
      child: CustomPaint(
        key: const ValueKey('chat'),
        painter: _PaintCounter(() => chatPaints++, chatTick),
        child: const SizedBox.expand(),
      ),
    );
  }
}

class _RealChatAreaPage extends LiveRoomPage {
  const _RealChatAreaPage(this.room);
  final _Room room;
  @override
  LiveRoomController get controller => room;
  @override
  Widget buildFollowList() => const SizedBox();
  @override
  Widget buildSettings() => const SizedBox();
}

void main() {
  setUp(() => Get.put<AppSettingsController>(_Settings()));
  tearDown(() => Get.reset());

  testWidgets('Windows与Android深浅色五种材质下聊天文字对比度与可读性稳定', (tester) async {
    final room = _Room();
    addTearDown(room.scrollController.dispose);
    final page = _Page(room);
    final settings = Get.find<AppSettingsController>();
    settings.chatTextSize.value = 18;
    final systemMessage = LiveMessage(
      type: LiveMessageType.chat,
      userName: 'LiveSysMessage',
      message: '弹幕已连接',
      color: LiveMessageColor.white,
    );
    final chatMessage = LiveMessage(
      type: LiveMessageType.chat,
      userName: ' 观众 \n ',
      message: '多行弹幕正文',
      color: LiveMessageColor.white,
    );
    final blankNameMessage = LiveMessage(
      type: LiveMessageType.chat,
      userName: '  \n  ',
      message: '无昵称正文',
      color: LiveMessageColor.white,
    );
    final chatList = Builder(
      builder: (context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          page.buildMessageItem(context, systemMessage),
          page.buildMessageItem(context, chatMessage),
          page.buildMessageItem(context, blankNameMessage),
        ],
      ),
    );
    double contrast(Color foreground, Color background) {
      final l1 = foreground.computeLuminance() + .05;
      final l2 = background.computeLuminance() + .05;
      return math.max(l1, l2) / math.min(l1, l2);
    }

    Future<void> verifyMatrix({
      required TargetPlatform platform,
      required Brightness brightness,
      required WindowMaterial material,
    }) async {
      final isDark = brightness == Brightness.dark;
      final baseTheme =
          (isDark ? AppStyle.darkTheme : AppStyle.lightTheme).copyWith(
        platform: platform,
      );
      final appearance = WindowAppearanceController(
        isWindows: platform == TargetPlatform.windows,
        isAndroid: platform == TargetPlatform.android,
      );
      appearance.effective.value = material;

      for (final bubbleOn in [true, false]) {
        settings.chatBubbleStyle.value = bubbleOn;
        final chatArea = page.buildOfficialChatArea(chatList);
        final host = platform == TargetPlatform.windows
            ? ColoredBox(
                color: appearance.tint(baseTheme),
                child: chatArea,
              )
            : MobileMaterialBackground(
                controller: appearance,
                child: chatArea,
              );
        await tester.pumpWidget(MaterialApp(
          theme: appearance.theme(baseTheme),
          home: Material(
            type: MaterialType.transparency,
            child: host,
          ),
        ));
        await tester.pumpAndSettle();
        final panel = tester.widget<ColoredBox>(
          find
              .ancestor(
                  of: find.byWidget(chatList),
                  matching: find.byType(ColoredBox))
              .first,
        );
        expect(panel.color, ChatPanelPalette.fromDark(isDark).surface);
        expect(panel.color.a, 1);

        final contents = find.byType(LiveMessageContent);
        expect(contents, findsNWidgets(2));
        final richTexts = tester
            .widgetList<Text>(
              find.descendant(of: contents, matching: find.byType(Text)),
            )
            .toList();
        final chatSpan = richTexts[0].textSpan! as TextSpan;
        final blankSpan = richTexts[1].textSpan! as TextSpan;
        expect(chatSpan.toPlainText(), '观众：多行弹幕正文');
        expect(blankSpan.toPlainText(), '无昵称正文');

        final nickname = chatSpan.style!;
        final body = (chatSpan.children!.single as TextSpan).style!;
        final system = tester.widget<Text>(find.text('弹幕已连接')).style!;
        expect(nickname.fontSize, 18);
        expect(body.fontSize, 18);
        expect(system.fontSize, 18);
        expect(nickname.height, greaterThanOrEqualTo(1.4));
        expect(body.height, greaterThanOrEqualTo(1.4));
        expect(system.height, greaterThanOrEqualTo(1.4));

        expect(contrast(nickname.color!, panel.color), greaterThanOrEqualTo(6.5));
        expect(contrast(body.color!, panel.color), greaterThanOrEqualTo(12.0));
        expect(contrast(system.color!, panel.color), greaterThanOrEqualTo(6.0));

        if (bubbleOn) {
          final bubble = tester.widget<Container>(
            find
                .ancestor(of: contents.first, matching: find.byType(Container))
                .first,
          );
          final decoration = bubble.decoration! as BoxDecoration;
          final bubbleColor = decoration.color!;
          expect(bubbleColor.a, 1);
          expect(bubbleColor, isNot(panel.color));
          expect(decoration.border, isNotNull);
          expect((decoration.border! as Border).top.width, 1.0);
          expect(contrast(nickname.color!, bubbleColor),
              greaterThanOrEqualTo(6.5));
          expect(contrast(body.color!, bubbleColor),
              greaterThanOrEqualTo(12.0));
        } else {
          expect(
            find.ancestor(of: contents, matching: find.byType(Container)),
            findsNothing,
          );
        }
      }
    }

    for (final platform in [TargetPlatform.windows, TargetPlatform.android]) {
      for (final brightness in Brightness.values) {
        for (final material in WindowMaterial.values) {
          await verifyMatrix(
            platform: platform,
            brightness: brightness,
            material: material,
          );
        }
      }
    }
  });

  testWidgets('聊天TabBar在深浅模式下均具备不透明背景容器', (tester) async {
    final room = _Room();
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      room.scrollController.dispose();
    });
    final realPage = _RealChatAreaPage(room);
    for (final brightness in Brightness.values) {
      final isDark = brightness == Brightness.dark;
      final palette = ChatPanelPalette.fromDark(isDark);
      await tester.pumpWidget(MaterialApp(
        theme: isDark ? AppStyle.darkTheme : AppStyle.lightTheme,
        home: Scaffold(
          body: Column(
            children: [realPage.buildMessageArea()],
          ),
        ),
      ));
      await tester.pumpAndSettle();
      final tabBarFinder = find.byType(TabBar);
      expect(tabBarFinder, findsOneWidget);
      final tabBar = tester.widget<TabBar>(tabBarFinder);
      expect(tabBar.labelColor, palette.tabSelected);
      expect(tabBar.unselectedLabelColor, palette.tabUnselected);
      final box = tester.widget<DecoratedBox>(
        find
            .ancestor(of: tabBarFinder, matching: find.byType(DecoratedBox))
            .first,
      );
      final decoration = box.decoration as BoxDecoration;
      expect(decoration.color, palette.tabBarSurface);
      expect(decoration.color!.a, 1);
    }
  });

  Future<_Page> mount(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 800);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final page = _Page(_Room());
    addTearDown(page.videoTick.dispose);
    addTearDown(page.chatTick.dispose);
    await tester.pumpWidget(GetMaterialApp(
        home: Builder(
      builder: (_) => page.buildPageUI(),
    )));
    await tester.pumpAndSettle();
    return page;
  }

  testWidgets('连续缩放只重新布局，不重复构造视频和聊天区', (tester) async {
    final page = await mount(tester);
    final initialVideo = page.videoBuilds;
    final initialChat = page.chatBuilds;
    for (var i = 1; i <= 30; i++) {
      tester.view.physicalSize = Size(1200 + i * 10, 800 + i * 2);
      await tester.pump(const Duration(milliseconds: 16));
      final videoRect = tester.getRect(find.byKey(const ValueKey('video')));
      final chatRect = tester.getRect(find.byKey(const ValueKey('chat')));
      expect(videoRect.right, chatRect.left);
      expect(chatRect.width, 300);
      expect(videoRect.bottom, chatRect.bottom);
    }
    // 输出计数便于比较优化前后的实际构造次数。
    debugPrint(
        '30 次 resize：视频 ${page.videoBuilds - initialVideo} 次，聊天 ${page.chatBuilds - initialChat} 次');
    expect(page.videoBuilds, initialVideo);
    expect(page.chatBuilds, initialChat);
  });

  testWidgets('视频帧与聊天更新分别重绘，互不带动另一侧重绘', (tester) async {
    final page = await mount(tester);
    final chatPaints = page.chatPaints;
    page.videoTick.value++;
    await tester.pump();
    expect(page.chatPaints, chatPaints);

    final videoPaints = page.videoPaints;
    page.chatTick.value++;
    await tester.pump();
    expect(page.videoPaints, videoPaints);
  });

  testWidgets('跨横竖布局边界时仍更新布局，再缩放不重复构造', (tester) async {
    final page = await mount(tester);
    tester.view.physicalSize = const Size(600, 900);
    await tester.pumpAndSettle();
    final videoRect = tester.getRect(find.byKey(const ValueKey('video')));
    final chatRect = tester.getRect(find.byKey(const ValueKey('chat')));
    expect(videoRect.width, 600);
    expect(videoRect.height, closeTo(600 / (16 / 9), 0.01));
    expect(chatRect.top, greaterThan(videoRect.bottom));
    final builds = page.videoBuilds;
    tester.view.physicalSize = const Size(620, 920);
    await tester.pumpAndSettle();
    expect(page.videoBuilds, builds);
  });

  testWidgets('同一帧多条聊天消息只安排一次自动滚动，消息完整保留', (tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    final room = _Room();
    for (var i = 0; i < 40; i++) {
      room.onWSMessage(LiveMessage(
        type: LiveMessageType.chat,
        userName: '用户',
        message: '$i',
        color: LiveMessageColor.white,
      ));
    }
    tester.binding.scheduleFrame();
    await tester.pump();
    expect(room.messages.length, 40);
    debugPrint('40 条聊天消息：滚动回调 ${room.scrolls} 次');
    expect(room.scrolls, 1);
    room.onWSMessage(LiveMessage(
      type: LiveMessageType.chat,
      userName: '用户',
      message: '下一帧',
      color: LiveMessageColor.white,
    ));
    tester.binding.scheduleFrame();
    await tester.pump();
    expect(room.scrolls, 2);
    room.disableAutoScroll.value = true;
    room.onWSMessage(LiveMessage(
      type: LiveMessageType.chat,
      userName: '用户',
      message: '手动上拉后继续收消息',
      color: LiveMessageColor.white,
    ));
    tester.binding.scheduleFrame();
    await tester.pump();
    expect(room.scrolls, 2);
    expect(room.messages.length, 42);
  });
}
