import 'package:get/get.dart';
import 'package:hive/hive.dart';
import 'package:simple_live_tv_app/app/log.dart';

class LocalStorageService extends GetxService {
  static LocalStorageService get instance => Get.find<LocalStorageService>();

  /// 首次运行
  static const String kFirstRun = "FirstRun";

  /// 缩放模式
  static const String kPlayerScaleMode = "ScaleMode";

  /// 网站排序
  static const String kSiteSort = "SiteSort";

  /// 首页排序
  static const String kHomeSort = "HomeSort";

  /// 内置默认 IPTV 源是否已初始化
  static const String kIptvDefaultInited = "IptvDefaultInited";
  static const String kIptvSourceEnabled = "IptvSourceEnabled";
  static const String kIptvCustomSources = "IptvCustomSources";
  static const String kIptvDeletedSources = "IptvDeletedSources";

  /// 预置源池版本：用于升级时自动启用新增预置源并使旧缓存失效
  static const String kIptvPresetVersion = "IptvPresetVersion";

  /// IPTV 聚合频道缓存（JSON，含时间戳），冷启动秒开与断网兜底
  static const String kIptvAggregatedCache = "IptvAggregatedCache";

  /// IPTV 上次手动选择的线路源名称，起播时优先命中
  static const String kIptvPreferredLineSource = "IptvPreferredLineSource";
  static const String kIptvRefreshScope = "IptvRefreshScope";
  static const String kIptvSourceHealth = "IptvSourceHealth";
  static const String kIptvLineKnownStatus = "IptvLineKnownStatus";
  static const String kIptvAutoRefreshOnEnter = "IptvAutoRefreshOnEnter";

  /// 多开布局间距
  static const String kMultiRoomGap = "MultiRoomGap";

  /// 显示模式
  /// * [0] 跟随系统
  /// * [1] 浅色模式
  /// * [2] 深色模式
  static const String kThemeMode = "ThemeMode";

  /// DEBUG模式
  static const String kDebugModeKey = "DebugMode";

  /// 弹幕大小
  static const String kDanmuSize = "DanmuSize";

  /// 弹幕速度
  static const String kDanmuSpeed = "DanmuSpeed";

  /// 弹幕区域
  static const String kDanmuArea = "DanmuArea";

  /// 弹幕透明度
  static const String kDanmuOpacity = "DanmuOpacity";

  /// 弹幕描边大小
  static const String kDanmuStrokeWidth = "DanmuStrokeWidth";

  /// 弹幕-屏蔽滚动
  static const String kDanmuHideScroll = "DanmuHideScroll";

  /// 弹幕-屏蔽底部
  static const String kDanmuHideBottom = "DanmuHideBottom";

  /// 弹幕-屏蔽顶部
  static const String kDanmuHideTop = "DanmuHideTop";

  /// 弹幕-顶部边距
  static const String kDanmuTopMargin = "DanmuTopMargin";

  /// 弹幕-底部边距
  static const String kDanmuBottomMargin = "DanmuBottomMargin";

  /// 弹幕开启
  static const String kDanmuEnable = "DanmuEnable";

  /// 显示弹幕表情
  static const String kDanmuRenderEmoji = "DanmuRenderEmoji";

  /// 重点动态
  static const String kLiveEventFlowEnable = "LiveEventFlowEnable";
  static const String kLiveEventFlowLimit = "LiveEventFlowLimit";
  static const String kLiveEventFlowOverlayEnable =
      "LiveEventFlowOverlayEnable";
  static const String kLiveEventFlowWindowSeconds =
      "LiveEventFlowWindowSeconds";
  static const String kLiveEventFlowDisplaySeconds =
      "LiveEventFlowDisplaySeconds";
  static const String kLiveEventFlowMinCount = "LiveEventFlowMinCount";

  /// 重复弹幕过滤
  static const String kDanmuDedupeEnable = "DanmuDedupeEnable";
  static const String kDanmuDedupeMode = "DanmuDedupeMode";
  static const String kDanmuDedupeWindow = "DanmuDedupeWindow";
  static const String kDanmuDedupeStep = "DanmuDedupeStep";

  /// 硬件解码
  static const String kHardwareDecode = "HardwareDecode";

  /// Windows 视频纹理渲染加速，与硬件解码独立。
  static const String kVideoRenderingAcceleration =
      "VideoRenderingAcceleration";

  /// 聊天区文字大小
  static const String kChatTextSize = "ChatTextSize";

  /// 聊天区间隔
  static const String kChatTextGap = "ChatTextGap";

  /// 聊天区-气泡样式
  static const String kChatBubbleStyle = "ChatBubbleStyle";

  /// 播放清晰度，0=低，1=中，2=高，3=记住上次
  static const String kQualityLevel = "QualityLevel";

  /// 蜂窝网络下播放清晰度，0=低，1=中，2=高，3=记住上次
  static const String kQualityLevelCellular = "QualityLevelCellular";

  /// 清晰度记忆：Map<siteId, {name, offset}>
  static const String kQualityMemory = "QualityMemory";

  /// 开启定时关闭
  static const String kAutoExitEnable = "AutoExitEnable";

  /// 定时关闭时间（分钟）
  static const String kAutoExitDuration = "AutoExitDuration";

  /// 房间内定时关闭时间（分钟）
  /// 需要一个不同的 key，因为用户在房间内设置的倒计时和全局的可能不同。
  static const String kRoomAutoExitDuration = "RoomAutoExitDuration";

  /// 播放器兼容模式
  static const String kPlayerCompatMode = "PlayerCompatMode";

  /// 播放器后台自动暂停
  static const String kPlayerAutoPause = "PlayerAutoPause";

  /// 遥控器OK键行为：0=显示/隐藏控制栏（默认） 1=暂停/继续
  static const String kOkKeyAction = "OkKeyAction";

  /// 全屏四角时钟：开关与位置（0=左上 1=右上 2=左下 3=右下，默认右上）
  static const String kPlayerClockEnable = "PlayerClockEnable";
  static const String kPlayerClockPosition = "PlayerClockPosition";

  /// 自定义分区列表（与移动端备份/局域网同步共享）
  static const String kCustomCategories = "CustomCategories";

  /// 播放器缓冲区大小
  static const String kPlayerBufferSize = "PlayerBufferSize";
  static const String kPlayerForceHttps = "PlayerForceHttps";
  static const String kAutoSwitchNextOnLiveEnd = "AutoSwitchNextOnLiveEnd";
  static const String kAutoSwitchNextOnPlaybackFailure =
      "AutoSwitchNextOnPlaybackFailure";

  /// 自动换台轮播列表：开关、顺序模式（0=顺序 1=随机）与成员快照
  static const String kAutoSwitchListEnabled = "AutoSwitchListEnabled";
  static const String kAutoSwitchListMode = "AutoSwitchListMode";
  static const String kAutoSwitchListItems = "AutoSwitchListItems";
  static const String kPlayerVolume = "PlayerVolume";
  static const String kVolumeBoostEnable = "VolumeBoostEnable";
  static const String kLogEnable = "LogEnable";
  static const String kMpvProfile = "MpvProfile";

  /// 自动全屏
  static const String kAutoFullScreen = "AutoFullScreen";

  /// 小窗隐藏弹幕
  static const String kPIPHideDanmu = "PIPHideDanmu";

  /// 哔哩哔哩cookie
  static const String kBilibiliCookie = "BilibiliCookie";

  /// 斗鱼cookie
  static const String kDouyuCookie = "DouyuCookie";

  /// 斗鱼本设备持久化设备号（匿名身份用）
  static const String kDouyuDeviceId = "DouyuDeviceId";

  /// 斗鱼扫码登录续期凭据
  static const String kDouyuLtp0 = "DouyuLtp0";
  static const String kDouyuPassportDid = "DouyuPassportDid";

  /// 抖音cookie
  static const String kDouyinCookie = "DouyinCookie";

  /// 快手 Cookie 与弹幕签名参数
  static const String kKuaishouCookie = "KuaishouCookie";
  static const String kKuaishouKww = "KuaishouKww";
  static const String kKuaishouCookieExpiresAt = "KuaishouCookieExpiresAt";

  /// 虎牙 Cookie（用于解锁会员清晰度挡位）
  static const String kHuyaCookie = "HuyaCookie";
  static const String kHuyaCookieExpiresAt = "HuyaCookieExpiresAt";

  ///主题色
  static const String kStyleColor = "kStyleColor";

  ///动态取色
  static const String kIsDynamic = "kIsDynamic";

  /// 提示哔哩哔哩登录
  static const String kBilibiliLoginTip = "BilibiliLoginTip";

  /// 开启自动更新关注
  static const String kAutoUpdateFollowEnable = "AutoUpdateFollowEnable";

  /// 定时自动更新关注间隔（分钟）
  static const String kUpdateFollowDuration = "AutoUpdateFollowDuration";

  /// 开启多线程更新关注
  static const String kUpdateFollowThreadCount = "UpdateFollowThreadCount";
  static const String kFollowPageSize = "FollowPageSize";
  static const String kFollowDisplayStyle = "FollowDisplayStyle";
  static const String kFollowOnlyLive = "FollowOnlyLive";
  static const String kFollowRefreshOnEnter = "FollowRefreshOnEnter";
  static const String kFollowShowLiveCover = "FollowShowLiveCover";
  static const String kFollowRefreshTaskState = "FollowRefreshTaskState";
  static const String kFollowRefreshTaskTargets = "FollowRefreshTaskTargets";
  static const String kHistorySortType = "HistorySortType";
  static const String kHistorySortDescending = "HistorySortDescending";
  static const String kFollowSortType = "FollowSortType";
  static const String kFollowSortDescending = "FollowSortDescending";

  /// 远程同步服务地址
  static const String kSyncServerUrl = "SyncServerUrl";

  /// 远程同步代理地址
  static const String kSyncProxyUrl = "SyncProxyUrl";

  static const String kWebDAVUri = "WebDAVUri";
  static const String kWebDAVUser = "WebDAVUser";
  static const String kWebDAVPassword = "kWebDAVPassword";
  static const String kWebDAVLastUploadTime = "kWebDAVLastUploadTime";
  static const String kWebDAVLastRecoverTime = "kWebDAVLastRecoverTime";

  late Box settingsBox;
  late Box<String> shieldBox;

  Future init() async {
    settingsBox = await Hive.openBox(
      "TVLocalStorage",
    );
    shieldBox = await Hive.openBox(
      "TVDanmuShield",
    );
  }

  T getValue<T>(dynamic key, T defaultValue) {
    try {
      var value = settingsBox.get(key, defaultValue: defaultValue) as T;
      Log.d("Get LocalStorage：$key");
      return value;
    } catch (e) {
      Log.logPrint(e);
      return defaultValue;
    }
  }

  Future setValue<T>(dynamic key, T value) async {
    Log.d("Set LocalStorage：$key");
    return await settingsBox.put(key, value);
  }

  Future removeValue<T>(dynamic key) async {
    Log.d("Remove LocalStorage：$key");
    return await settingsBox.delete(key);
  }
}
