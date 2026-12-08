# Simple Live 系统架构说明（ARCHITECTURE.md）

本文档说明 Simple Live 的仓库布局、核心模块职责、端到端播放与断流恢复链路，以及 **Windows 与 Android 双端隔离边界**。架构演进与修改约束同步遵循 [AGENTS.md](AGENTS.md) 与领域文档 [docs/agents/domain.md](docs/agents/domain.md)。

---

## 一、仓库顶层结构

| 目录 / 文件 | 定位 | 核心职责与约束 |
| --- | --- | --- |
| `simple_live_core/` | 公共业务核心库（Dart `1.0.3`） | 封装四平台 API、页面兜底、流地址解析、弹幕协议与 JS 签名（依赖 `dio` + `dio_http2_adapter`、`dart_quickjs`、`protobuf`、`tars_dart`） |
| `simple_live_app/` | 主客户端应用（Flutter `2.0.25+28089`） | 承载 Windows 桌面端与 Android 移动端 UI、播放会话状态机、双端视频渲染配置、弹幕调度与同步服务 |
| `simple_live_app/packages/` | 锁定本地覆盖包 | `media_kit`（`1.2.6`）、`media_kit_video`（`2.0.1`）、`flutter_inappwebview_windows`（`0.6.0`），通过 `simple_live_app/pubspec.yaml` `dependency_overrides` 锁定 |
| `simple_live_tv_app/` | Android TV 独立工程 | 复用 `simple_live_core`，面向大屏遥控交互 |
| `simple_live_console/` | 命令行调试工程 | 直接调用 `simple_live_core` 接口进行离线或联机验证 |
| `docs/` 与 `GLOSSARY.md` | 协作与领域档案 | 包含 `docs/agents/` 协作规则、`docs/adr/` 架构决策及历史性能验收归档 |
| `tools/` | 本地构建与辅助脚本 | 如 `tools/android-build/jdk21-compat.init.gradle` 等编译辅助工具 |

---

## 二、核心层架构：`simple_live_core`

1. **统一抽象接口**（`simple_live_core/lib/src/interface/`）
   - `live_site.dart`：定义推荐、分类、搜索、房间详情、画质列表、播放地址等平台统一契约。
   - `live_danmaku.dart`：定义弹幕连接、心跳与断线生命周期接口。
2. **四平台站点实现**（`simple_live_core/lib/src/`）
   - `bilibili_site.dart`、`douyu_site.dart`、`huya_site.dart`、`douyin_site.dart`。
   - 其中 `DouyinSite` 支持按构造函数参数 `strictQuality` 切换画质解析严格度（由上层 `simple_live_app/lib/app/sites.dart` 按端传参）。
3. **弹幕与表情子系统**（`simple_live_core/lib/src/danmaku/`）
   - 包含 `bilibili_danmaku.dart`、`douyin_danmaku.dart`、`douyu_danmaku.dart`、`huya_danmaku.dart` 及其底层 Protobuf / TARS 编解码与 `emoticon_parser.dart` / `platform_emoticons.dart`。
4. **网络与 JS 签名隔离**
   - `simple_live_core/lib/src/common/`：`http_client.dart`、`adaptive_http2_adapter.dart`、`request_pool.dart`（并发去重）、`native_hls_resolver.dart`、`web_socket_util.dart`、`core_error.dart`。
   - `simple_live_core/lib/src/scripts/`：`douyin_sign.dart` / `douyin_sign_worker.dart` 与 `douyu_sign.dart` / `douyu_sign_worker.dart`，通过 `dart_quickjs` 在 Isolate Worker 中计算平台签名。

---

## 三、主应用架构：`simple_live_app`

### 1. 应用装配与状态管理

- **启动入口**（`simple_live_app/lib/main.dart`）：初始化 `DirectNetwork`、配置图片缓存上限（`500` 张 / `64 MiB`）、启用 HTTP/2（`kDefaultHttp2Hosts` 显式排除 `live.douyin.com`）、初始化 Hive 与服务，并在 `AppLifecycleState.detached` 清理 `PlayerPool.instance.clear()`。
- **配置与持久层**：
  - `simple_live_app/lib/app/controller/app_settings_controller.dart`（GetX 全局配置）
  - `simple_live_app/lib/services/local_storage_service.dart` & `db_service.dart`（Hive `localstorage`、关注与历史数据库）
- **路由与功能模块**（`simple_live_app/lib/routes/`、`simple_live_app/lib/modules/`）：
  - `indexed/`（主框架）、`home/`（首页推荐）、`category/`（全平台分类）、`follow_user/`（关注列表与分类分组）、`live_room/`（直播间主链路）、`multi_view/`（多画面）、`search/`（网页搜索跳转）、`settings/`（设置页，含 `play_settings_page.dart`）、`sync/`（WebDAV/局域网/远程同步）、`mine/`（账号与历史）、`other/`（调试日志等）。

### 2. 直播间端到端播放与恢复链路

```text
进入房间 (RoomStartupCache 预取 / RequestPool 请求去重)
  └─> 获取详情与流地址 (LiveSite: getRoomDetail -> getPlayQualites -> getPlayUrls)
  └─> 线路测速优选 (StreamRouteProber + PlaybackRouteHistory)
  └─> 构建平台配置 (PlayerProfile: firstFrame 轻探针 -> startup -> steady / adaptive)
  └─> 提交播放器 (PlayerController + media_kit / libmpv)
        ├─ 监控层: NativePlaybackEvents (独立 weak client 轮询终态事件) + PlaybackDiagnostics
        ├─ 追帧层: LiveCatchupController (低缓冲/进度门限平滑追帧)
        └─ 恢复层: PlaybackSession (maxConsecutiveRecoveryFailures=5, 指数退避 500ms/1s/2s) -> 备线切换 / 重拉地址
```

---

## 四、Windows 与 Android 双端隔离矩阵

公共模块（`simple_live_core`、`live_room_controller.dart`、`player_controller.dart`、`player_profile.dart`、`playback_session.dart` 等）负责统一调度，但底层参数、渲染、音频与生命周期严格按平台分支隔离：

| 维度 | Windows 桌面端基线 | Android 移动端基线 |
| --- | --- | --- |
| **原生渲染引擎与补丁** | `simple_live_app/windows/media_kit_video.cmake` 锁定 `mpv-dev-x86_64-20261111`（`libmpv` v0.42.0+）及 `media_kit_video 2.0.1` ANGLE / `d3d11-egl` 零拷贝与线程安全析构补丁 | `simple_live_app/android/app/src/main/AndroidManifest.xml` 强制 `EnableImpeller=false`，使用 Skia OpenGL ES 与 `libmpv` 协同，避免 Vulkan ImageReader / Adreno UBWC 花屏 |
| **纹理采样质量** | `video_filter_quality.dart` 返回 `FilterQuality.medium` | 固定返回 `FilterQuality.low`（双线性采样，避免外部 `SurfaceTexture` mipmap 花屏） |
| **画质与着色器策略** | `windows_video_quality.dart` + `windows_shader_assets.dart`：内置 `FSRCNNX_x2_8-0-4-1.glsl`、`ewa_lanczossharp`/`spline36`、`deband=yes`、`hdr-compute-peak=yes`、FBO 物理尺寸计算 `computeOutputSize` 及丢帧自动降级 | `mobile_video_quality.dart`：单通道 GLES 轻量配置（`bilinear`、`fbo-format=rgba8`、`dither=no`、`deband=no`、`hdr-compute-peak=no`） |
| **音频输出与共存** | `wasapi`、`audio-exclusive=no`、`audio-buffer=0.5` | `ao=audiotrack,opensles`、`audio-buffer=0.3`，不主动抢占系统音频焦点，保持多应用声音共存 |
| **默认缓冲与 `mpv` 参数** | `playerBufferSize=256MB`、`cache-secs=30`、稳态 `cache-pause-wait='0.8'`；非首帧 `probesize='5000000'` | `playerBufferSize=64MB`、`cache-secs` 按网分档（WiFi `15` / 蜂窝 `10` / 弱网 `8`）、`cache-pause-wait`（首帧 `0.3` / 起播 `1.5` / 稳态 `1.0|1.2|1.5` / 自适应 `2`）；首帧 `probesize='524288'`，其余阶段恢复 `'5000000'` |
| **实例复用与释放** | 单实例管理 + Windows `VideoOutput` 线程安全析构 | `PlayerPool`（`player_pool.dart`）热复用与参数重置；异常句柄 `markPoolEntryTainted()` 禁止回池；`AppLifecycleState.detached` 自动清空复用池 |
| **全屏、后台与系统服务** | 窗口全屏退出恢复与桌面托盘 / `window_manager` 材质控制（`window_appearance_controller.dart`） | `SystemUiMode.immersiveSticky` 沉浸全屏；`MainActivity.kt` + `MediaPlaybackForegroundService.kt` 后台听播服务；后台自动暂停弹幕 WebSocket 并于回前台重连（不提供手动关闭开关） |
| **平台特性差异** | `DouyinSite(strictQuality: true)`（`simple_live_app/lib/app/sites.dart`）；点击分享默认弹出应用内分享窗（`room_share_dialog.dart`） | `DouyinSite(strictQuality: false)`；保留手选清晰度与全部备用线路，不做弱网自动降清晰度；始终运行于最高设备性能配置 |

---

## 五、相关规范与演进索引

- [AGENTS.md](AGENTS.md)：AI 开发规范、高风险熔断规则与回归测试清单
- [BUILD.md](BUILD.md)：编译工具链、Windows EXE 打包与 Android `arm64-v8a` APK 构建校验指南
- [GLOSSARY.md](GLOSSARY.md) & `docs/adr/`：领域术语表与架构决策记录（参见 [docs/agents/domain.md](docs/agents/domain.md)）
