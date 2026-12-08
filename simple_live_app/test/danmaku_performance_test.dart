import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_live_app/widgets/danmaku/danmaku_controller.dart';
import 'package:simple_live_app/widgets/danmaku/danmaku_screen.dart';
import 'package:simple_live_app/widgets/danmaku/models/danmaku_content_item.dart';
import 'package:simple_live_app/widgets/danmaku/models/danmaku_option.dart';
import 'package:simple_live_app/widgets/danmaku/scroll_danmaku_painter.dart';
import 'package:simple_live_app/widgets/danmaku/special_danmaku_painter.dart';
import 'package:simple_live_app/widgets/danmaku/utils/utils.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(DmUtils.clearImageCache);

  testWidgets('DmUtils 弹幕光栅缓存支持命中复用并在 256 条上限处 LRU 淘汰', (tester) async {
    DmUtils.clearImageCache();
    expect(DmUtils.maxCachedImages, 256);

    ({ui.Image image, bool fromCache}) acquireText(String text) {
      final item = DanmakuContentItem(text);
      final paragraph = DmUtils.generateParagraph(
        content: item,
        fontSize: 16,
        fontWeight: 4,
      );
      addTearDown(paragraph.dispose);
      return DmUtils.acquireDanmakuImage(
        contentParagraph: paragraph,
        content: item,
        fontSize: 16,
        fontWeight: 4,
        strokeWidth: 2,
        devicePixelRatio: 1.0,
      );
    }

    final first = acquireText('dm-0');
    addTearDown(first.image.dispose);
    expect(first.fromCache, isFalse);

    final hit = acquireText('dm-0');
    addTearDown(hit.image.dispose);
    expect(hit.fromCache, isTrue);

    for (var i = 1; i <= 270; i++) {
      final entry = acquireText('dm-$i');
      entry.image.dispose();
    }

    expect(DmUtils.cachedImageCount, DmUtils.maxCachedImages);
    expect(
      DmUtils.hasCachedImage(
        content: DanmakuContentItem('dm-0'),
        fontSize: 16,
        fontWeight: 4,
        strokeWidth: 2,
        devicePixelRatio: 1.0,
      ),
      isFalse,
    );
    expect(
      DmUtils.hasCachedImage(
        content: DanmakuContentItem('dm-270'),
        fontSize: 16,
        fontWeight: 4,
        strokeWidth: 2,
        devicePixelRatio: 1.0,
      ),
      isTrue,
    );

    DmUtils.clearImageCache();
    expect(DmUtils.cachedImageCount, 0);
  });

  testWidgets('高并发弹幕异步光栅化在研上限 4 个、超预算排队延迟并在空闲帧排空，自身/已缓存豁免',
      (tester) async {
    DmUtils.clearImageCache();
    late DanmakuController controller;
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SizedBox(
            width: 600,
            height: 360,
            child: DanmakuScreen(
              createdController: (c) => controller = c,
              option: const DanmakuOption(
                safeArea: false,
                duration: 12,
                fontSize: 16,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    // 在组件完成首帧 DPR 测量后预热缓存，保证设备像素比一致且不被 didChangeDependencies 清空。
    final warmParagraph = DmUtils.generateParagraph(
      content: DanmakuContentItem('cached-bullet'),
      fontSize: 16,
      fontWeight: 4,
    );
    final warmed = DmUtils.acquireDanmakuImage(
      contentParagraph: warmParagraph,
      content: DanmakuContentItem('cached-bullet'),
      fontSize: 16,
      fontWeight: 4,
      strokeWidth: 1.5,
      devicePixelRatio: tester.view.devicePixelRatio,
    );
    warmParagraph.dispose();
    warmed.image.dispose();

    for (var i = 0; i < 10; i++) {
      controller.addDanmaku(DanmakuContentItem('burst-$i'));
    }
    controller.addDanmaku(DanmakuContentItem('cached-bullet'));
    controller.addDanmaku(DanmakuContentItem('mine-bullet', selfSend: true));

    // 当帧最多允许 4 个非己方未缓存弹幕启动异步光栅化，其余进入空闲队列；已缓存和己方弹幕直通。
    expect(controller.inFlightRasterCount, lessThanOrEqualTo(4));
    expect(controller.pendingQueueLength, greaterThan(0));
    expect(controller.overBudgetFrameCount, 1);
    expect(
      controller.scrollDanmaku.any((item) => item.content.selfSend),
      isTrue,
    );
    expect(
      controller.scrollDanmaku.any((item) => item.content.text == 'cached-bullet'),
      isTrue,
    );

    for (var i = 0; i < 20 && controller.pendingQueueLength > 0; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(controller.pendingQueueLength, 0);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('无特殊弹幕时不触发 SpecialDanmakuPainter 刷新，且 15ms 微秒节流生效',
      (tester) async {
    late DanmakuController controller;
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SizedBox(
            width: 500,
            height: 240,
            child: DanmakuScreen(
              createdController: (c) => controller = c,
              option: const DanmakuOption(safeArea: false, duration: 10),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    controller.addDanmaku(DanmakuContentItem('scroll-only', selfSend: true));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pump(const Duration(milliseconds: 15));

    final paints = tester.widgetList<CustomPaint>(find.byType(CustomPaint));
    final scrollPaint = paints.firstWhere((w) => w.painter is ScrollDanmakuPainter);
    final specialPaint =
        paints.firstWhere((w) => w.painter is SpecialDanmakuPainter);
    expect((scrollPaint.painter as ScrollDanmakuPainter).tick, 31);
    expect((specialPaint.painter as SpecialDanmakuPainter).tick, 0);

    controller.addDanmaku(
      SpecialDanmakuContentItem(
        'special-dm',
        duration: 1000,
        color: Colors.white,
        fontSize: 16,
        translateXTween: Tween<double>(begin: 0, end: 1),
        translateYTween: Tween<double>(begin: 0.5, end: 0.5),
      ),
    );
    await tester.pump(const Duration(milliseconds: 16));
    final updatedSpecial = tester
        .widgetList<CustomPaint>(find.byType(CustomPaint))
        .firstWhere((w) => w.painter is SpecialDanmakuPainter);
    expect((updatedSpecial.painter as SpecialDanmakuPainter).tick, 47);

    await tester.pumpWidget(const SizedBox());
  });
}
