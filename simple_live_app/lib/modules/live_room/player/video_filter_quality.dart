import 'dart:io';
import 'dart:ui' show FilterQuality;

/// 视频纹理的采样质量。
///
/// 移动端的视频帧经 `Texture`（Android 的 SurfaceTexture / iOS 的 CVPixelBuffer）
/// 交给 Flutter 合成器。`FilterQuality.medium` 会要求合成器对这张外部纹理生成
/// 并采样 mipmap，而外部纹理没有可写的 mip 链：Impeller 在该路径上会残留无效的
/// 纹理绑定状态，结果是整屏出现彩色条带（花屏），连标题栏、关注列表这些与视频
/// 无关的区域也会一起坏掉。
///
/// 因此移动端固定使用 `low`（双线性采样，也是 2.0.25 之前的行为），只有桌面端
/// 保留 `medium`，用 mipmap 换取非整数缩放时的锐度。
FilterQuality videoTextureFilterQuality({bool? isWindows}) =>
    (isWindows ?? Platform.isWindows)
        ? FilterQuality.medium
        : FilterQuality.low;
