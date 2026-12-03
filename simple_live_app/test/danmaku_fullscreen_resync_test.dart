import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_live_app/widgets/danmaku/danmaku_controller.dart';
import 'package:simple_live_app/widgets/danmaku/danmaku_screen.dart';
import 'package:simple_live_app/widgets/danmaku/models/danmaku_content_item.dart';
import 'package:simple_live_app/widgets/danmaku/models/danmaku_option.dart';

/// 回归测试：全屏 ↔ 窗口切换后弹幕层必须立刻恢复接收与绘制。
///
/// 关键点在于「按旧宽度出生的弹幕」——退出全屏后宽度从 2K 掉到 1K 左右，
/// 这些弹幕的 `xPosition` 已经跑到视口右侧之外，画不出来却仍然占着轨道，
/// 轨道判定（`_scrollCanAddToTrack`）和节流计数都会把它们当成有效占位，
/// 于是新弹幕被静默丢弃，屏幕上就只剩退出全屏前那一层旧弹幕。
const _option = DanmakuOption(safeArea: false, duration: 20);

Future<void> _pumpCanvas(
  WidgetTester tester,
  ValueNotifier<Size> viewport,
  ValueChanged<DanmakuController> onCreated,
) async {
  await tester.pumpWidget(MaterialApp(
    home: Center(
      child: ValueListenableBuilder<Size>(
        valueListenable: viewport,
        builder: (context, size, child) {
          return SizedBox(
            width: size.width,
            height: size.height,
            child: child,
          );
        },
        // 复用同一个 child 实例，模拟播放器布局切换但画布 State 不被销毁。
        child: DanmakuScreen(
          createdController: onCreated,
          option: _option,
        ),
      ),
    ),
  ));
}

void main() {
  testWidgets('退出全屏后回收旧宽度残留弹幕并立即接收新弹幕', (tester) async {
    final viewport = ValueNotifier(const Size(760, 240));
    late DanmakuController controller;
    await _pumpCanvas(tester, viewport, (c) => controller = c);

    controller.addDanmaku(DanmakuContentItem('全屏状态下发出的一条比较长的弹幕'));
    await tester.pump();
    expect(controller.scrollDanmaku.length, 1,
        reason: '全屏时弹幕应正常进入画布');
    expect(controller.scrollDanmaku.single.xPosition, 760,
        reason: '弹幕从视口右边界出生');

    // 退出全屏：宽度缩回窗口尺寸。
    viewport.value = const Size(340, 240);
    await tester.pump();
    expect(controller.scrollDanmaku, isEmpty,
        reason: '旧宽度下出生的弹幕已跑出视口，必须当场回收，不能留着占轨道');

    controller.addDanmaku(DanmakuContentItem('窗口模式下的新弹幕'));
    await tester.pump();
    expect(controller.scrollDanmaku.length, 1,
        reason: '轨道清理后新弹幕必须能立刻进来，而不是被旧弹幕堵死');
    expect(controller.scrollDanmaku.single.xPosition, 340);

    await tester.pumpWidget(const SizedBox());
    viewport.dispose();
  });

  testWidgets('洪峰后退出全屏，残留不会被当成占屏数饿死新弹幕', (tester) async {
    final viewport = ValueNotifier(const Size(760, 240));
    late DanmakuController controller;
    await _pumpCanvas(tester, viewport, (c) => controller = c);

    for (var i = 0; i < 140; i++) {
      controller.addDanmaku(DanmakuContentItem('洪峰弹幕 $i'));
    }
    await tester.pump();
    final activeBefore = controller.scrollDanmaku.length;
    expect(activeBefore, greaterThan(0));

    viewport.value = const Size(340, 240);
    await tester.pump();
    final activeAfter = controller.scrollDanmaku.length;
    expect(activeAfter, lessThan(activeBefore),
        reason: '缩小视口后按旧宽度排布的弹幕应被批量回收');

    // 房间侧限流看的是 `scrollDanmaku.length`：残留不清空就会一直把新弹幕
    // 挡在门外，屏幕上只剩退出全屏前那一层旧弹幕——这正是本次要修的现象。
    controller.addDanmaku(DanmakuContentItem('退出全屏后新来的弹幕'));
    await tester.pump();
    expect(controller.scrollDanmaku.length, greaterThan(activeAfter),
        reason: '回收残留后轨道必须立刻空出来，新弹幕不能再被静默丢弃');

    await tester.pumpWidget(const SizedBox());
    viewport.dispose();
  });

  testWidgets('布局切换搬动画布后可继续接收弹幕且不重复登记', (tester) async {
    final key = GlobalKey();
    var created = 0;
    late DanmakuController controller;
    final canvas = DanmakuScreen(
      key: key,
      createdController: (c) {
        created++;
        controller = c;
      },
      option: _option,
    );

    // 窗口布局：画布在一个居中定宽容器里。
    await tester.pumpWidget(MaterialApp(
      home: Center(
        child: SizedBox(width: 600, height: 240, child: canvas),
      ),
    ));
    controller.addDanmaku(DanmakuContentItem('窗口布局下的弹幕'));
    await tester.pump();
    expect(controller.scrollDanmaku.length, 1);
    expect(created, 1);

    // 全屏布局：画布被搬到另一套父级结构里（真实播放器就是这样换 Stack）。
    await tester.pumpWidget(MaterialApp(
      home: Column(
        children: [
          Expanded(
            child: SizedBox(width: 760, height: 240, child: canvas),
          ),
        ],
      ),
    ));
    await tester.pump();
    expect(tester.takeException(), isNull, reason: '搬动画布不应抛异常');
    expect(created, 2,
        reason: '画布被搬动（重新 activate）时要再登记一次控制器');
    expect(controller.scrollDanmaku, isNotEmpty,
        reason: '搬动只是换父级，已在飞的弹幕不该被清掉');

    // 搬动之后房间继续推弹幕，必须能进画布。
    final before = controller.scrollDanmaku.length;
    controller.addDanmaku(DanmakuContentItem('搬动后的新弹幕'));
    await tester.pump();
    expect(controller.scrollDanmaku.length, greaterThan(before));

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('resync 会把画布重新登记给房间且可重复调用', (tester) async {
    final viewport = ValueNotifier(const Size(800, 240));
    var created = 0;
    late DanmakuController controller;
    await _pumpCanvas(tester, viewport, (c) {
      created++;
      controller = c;
    });
    expect(created, 1);
    final first = controller;

    controller.resync();
    expect(created, 2, reason: '重挂必须重新登记控制器，房间才能指向当前画布');
    expect(identical(controller, first), isTrue, reason: '重挂不应更换控制器实例');

    // 幂等：反复调用不会堆积额外状态，也不会抛错。
    controller.resync();
    controller.resync();
    expect(created, 4);
    expect(identical(controller, first), isTrue);

    await tester.pumpWidget(const SizedBox());
    viewport.dispose();
  });

  testWidgets('首帧布局前收到弹幕不抛错，布局完成后可正常进入', (tester) async {
    final viewport = ValueNotifier(Size.zero);
    late DanmakuController controller;
    await _pumpCanvas(tester, viewport, (c) => controller = c);

    // 布局尚未给出有效尺寸：此时房间推来的弹幕不能把消息回调打断。
    controller.addDanmaku(DanmakuContentItem('布局前的弹幕'));
    await tester.pump();
    expect(controller.scrollDanmaku, isEmpty);

    viewport.value = const Size(600, 240);
    await tester.pump();
    controller.addDanmaku(DanmakuContentItem('布局后的弹幕'));
    await tester.pump();
    expect(controller.scrollDanmaku.length, 1,
        reason: '轨道表补齐后弹幕应恢复接收');

    await tester.pumpWidget(const SizedBox());
    viewport.dispose();
  });

  testWidgets('清空后绘制层收到通知，不会残留上一帧画面', (tester) async {
    final viewport = ValueNotifier(const Size(600, 240));
    late DanmakuController controller;
    await _pumpCanvas(tester, viewport, (c) => controller = c);

    controller.addDanmaku(DanmakuContentItem('待清理弹幕'));
    await tester.pump();
    expect(controller.scrollDanmaku.length, 1);

    controller.clear();
    await tester.pump();
    expect(controller.scrollDanmaku, isEmpty);

    await tester.pumpWidget(const SizedBox());
    viewport.dispose();
  });
}
