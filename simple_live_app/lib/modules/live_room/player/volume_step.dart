/// 鼠标滚轮一格对应的音量步进（百分比）。
const double kVolumeWheelStep = 5;

/// 按滚轮方向计算新音量：向上滚（delta < 0）加，向下滚减，结果夹在 0~100。
///
/// 单直播间、多窗口视图与音量卡片共用同一套步进，避免各处手感不一致。
double volumeAfterScroll(double currentVolume, double scrollDeltaY) {
  if (scrollDeltaY == 0) return currentVolume;
  return (currentVolume + (scrollDeltaY < 0 ? kVolumeWheelStep : -kVolumeWheelStep))
      .clamp(0, 100)
      .toDouble();
}
