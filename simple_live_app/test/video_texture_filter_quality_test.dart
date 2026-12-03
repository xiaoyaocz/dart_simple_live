import 'dart:io' show Platform;
import 'dart:ui' show FilterQuality;

import 'package:flutter_test/flutter_test.dart';
import 'package:simple_live_app/modules/live_room/player/video_filter_quality.dart';

/// 回归测试：移动端视频纹理必须使用双线性采样。
///
/// 2.0.25 的一次提交把这里从 `Platform.isWindows ? medium : low` 改成了全平台
/// `medium`。Android 的外部纹理（SurfaceTexture）没有可写 mip 链，Impeller 在
/// mipmap 采样路径上会残留无效纹理绑定，实机表现为整屏彩色条带花屏——连不播放
/// 视频的关注列表、标题栏也一起坏掉。这里锁住「只有桌面用 medium」这条不变量。
void main() {
  test('移动端使用 low', () {
    expect(videoTextureFilterQuality(isWindows: false), FilterQuality.low);
  });

  test('桌面端保留 medium', () {
    expect(videoTextureFilterQuality(isWindows: true), FilterQuality.medium);
  });

  test('未显式指定时跟随当前平台', () {
    expect(
      videoTextureFilterQuality(),
      Platform.isWindows ? FilterQuality.medium : FilterQuality.low,
    );
  });
}
