import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

/// 滚轮事件的“作用域围栏”，用于浮层（关注抽屉、弹幕面板等）。
///
/// 背景：播放器表面挂着一个全局音量滚轮监听；而 `Scrollable` 只有在
/// 自己**确实能滚动**时才会向 [PointerSignalResolver] 注册（见
/// `Scrollable._receivedPointerSignal`：到达顶部/底部、delta 与轴向不符时直接
/// 返回不注册）。于是列表滚到边界、或滚轮落在标题栏/分类标签/面板空隙这些
/// 非滚动区时，事件会顺着命中链落到下层的音量监听，出现“滚列表顺带改音量”。
///
/// 把浮层包一层本组件：
/// * 内层可滚动的列表照旧优先滚动——它注册得更早，解析器只认第一个；
/// * 一旦内层无人受理，这里用一个空回调占位，音量监听就收不到该事件。
///
/// [HitTestBehavior.translucent] 保证只拦截“滚轮信号”，点击/手势的原有
/// 穿透行为不变。
class ScrollWheelShield extends StatelessWidget {
  const ScrollWheelShield({
    super.key,
    required this.child,
    this.enabled = true,
  });

  final Widget child;

  /// 关闭时只是不接管滚轮（回调为空），节点结构保持不变。
  ///
  /// 这里刻意不做 `if (!enabled) return child;`：那会让 enabled 翻转时
  /// 子树深度变化，整个浮层被重新挂载，State（滚动位置、搜索词）随之丢失。
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerSignal: !enabled
          ? null
          : (event) {
              if (event is! PointerScrollEvent ||
                  event.scrollDelta == Offset.zero) {
                return;
              }
              // 若内层 Scrollable 已经注册，这里会被解析器忽略（first-wins）。
              GestureBinding.instance.pointerSignalResolver
                  .register(event, (_) {});
            },
      child: child,
    );
  }
}
