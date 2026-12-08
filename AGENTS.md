# Simple Live 项目永久开发规范（AGENTS.md）

> **最终开发原则：稳定优先于功能，兼容优先于重构，最小改动优先于大规模修改。**
>
> 当前 Windows（基线提交 `8287604` / `tag27`）与 Android 播放架构已完成多轮加载速度、稳定性与断流恢复优化。任何后续开发必须以保护当前稳定版本为最高优先级，新增功能一律建立在现有稳定环境之上，不得以牺牲加载速度、播放稳定性或另一平台体验为代价；每次只解决当前任务，不擅自扩展需求。

---

## Agent 协作与工作流指针

执行以下类型任务前，先读取对应规范文件：

- **Issue tracker**：本仓库使用 GitHub Issues（`xiaofeng3539/dart_simple_live`）管理任务与规格；创建、读取或更新任务前，读取 [docs/agents/issue-tracker.md](docs/agents/issue-tracker.md)。
- **Triage labels**：问题分类与状态迁移前，读取 [docs/agents/triage-labels.md](docs/agents/triage-labels.md)。
- **Domain docs**：采用 `single-context` 统一领域文档布局；探索业务代码、命名领域概念或调整架构前，读取 [docs/agents/domain.md](docs/agents/domain.md)（及根目录 [GLOSSARY.md](GLOSSARY.md)、`docs/adr/`）。
- **Desktop automation**：涉及操控电脑界面或桌面端实机验证时，先读取 [docs/agents/desktop-automation.md](docs/agents/desktop-automation.md)，统一使用 `vercel-labs/agent-desktop`。
- **Build targets**：仅构建 **Windows x64 EXE 安装包**与 **Android `arm64-v8a`（v8）APK**，不构建通用包或其他平台/架构/格式；执行编译或打包前，读取 [docs/agents/build-targets.md](docs/agents/build-targets.md)。
- **Architecture**：了解仓库分层、核心播放器链路及 Windows/Android 双端隔离对照前，读取 [ARCHITECTURE.md](ARCHITECTURE.md)。
- **Build & Packaging**：执行完整环境检查、Windows/Android 编译与打包校验前，读取 [BUILD.md](BUILD.md)（目标限制仍以 [docs/agents/build-targets.md](docs/agents/build-targets.md) 为准）。
- **Project & Releases**：了解项目定位、启动方式及已验证发布/提交历史，参考 [README.md](README.md) 与 [CHANGELOG.md](CHANGELOG.md)。

---

## 一、最高优先级：保护现有环境

仓库由主应用 `simple_live_app/`、公共核心库 `simple_live_core/` 及独立子应用 `simple_live_tv_app/`、`simple_live_console/` 组成。**当前正常工作的 Windows 与 Android 播放链路视为稳定基线**：

1. **禁止架构性破坏**：不得随意重构、替换或重写已稳定的双端播放架构。
2. **新功能独立隔离**：优先采用独立模块实现新能力，只做最小必要接口集成，避免为单一功能修改大量公共核心代码。
3. **锁定底层技术栈**：不得擅自更换播放器（`media_kit` / `libmpv`）、网络框架（`dio` + `dio_http2_adapter`）、脚本引擎（`dart_quickjs`）、解码方式及核心播放参数。
4. **锁定依赖与构建环境**：不得未经验证升级依赖或修改工具链；严禁擅自移除 `simple_live_app/pubspec.yaml` 中已验证的本地 `dependency_overrides`（`packages/media_kit` `1.2.6`、`packages/media_kit_video` `2.0.1`、`packages/flutter_inappwebview_windows` `0.6.0`）及兼容性固定版本（如 `flutter_smart_dialog: 4.9.8+10`）。
5. **保护本地工作区**：禁止覆盖、删除或重置用户尚未提交的 Git 修改。
6. **严禁跨端回归**：不允许为修复一端问题而破坏另一端原有行为或引入新故障。
7. **删除须同步清理**：移除功能或设置项时，必须同步清理 UI、配置读写、状态管理、底层调用与历史配置兼容逻辑。

---

## 二、Windows 与 Android 双端隔离

公共业务逻辑可复用，但平台专属底层实现严格隔离；**修改任何共享模块时，必须同时评估 Windows 与 Android 的影响**。

### 1. 共享核心层（改动前双端评估）

- **平台解析与接口**：`simple_live_core/lib/src/douyin_site.dart`、`huya_site.dart`、`douyu_site.dart`、`bilibili_site.dart`。
- **网络栈**：`simple_live_core/lib/src/common/http_client.dart`、`adaptive_http2_adapter.dart`；`simple_live_app/lib/main.dart` 启用 HTTP/2 并显式排除 `live.douyin.com`；`simple_live_app/lib/services/direct_network.dart` 保持直连策略。
- **路由与播放会话控制**：
  - `simple_live_app/lib/modules/live_room/live_room_controller.dart`、`playback_session.dart`
  - `simple_live_app/lib/modules/live_room/player/player_controller.dart`、`player_profile.dart`、`native_playback_events.dart`
  - `simple_live_app/lib/services/player_output_policy.dart`、`stream_route_prober.dart`、`playback_route_history.dart`、`live_catchup_controller.dart`、`room_startup_cache.dart`、`playback_diagnostics.dart`、`startup_trace.dart`

### 2. Windows 专属基线（严禁复制到 Android）

- **原生播放器与渲染补丁**：`simple_live_app/windows/media_kit_video.cmake` 锁定 `mpv-dev-x86_64-20261111-git-bcde6b93cc.7z`（`libmpv` v0.42.0+）及 `media_kit_video 2.0.1` 的 ANGLE / `d3d11-egl` 零拷贝与线程安全析构补丁；`simple_live_app/windows/CMakeLists.txt` 强制 `/utf-8`、`permission_handler_windows_plugin` 协程兼容定义及 `dart_quickjs.dll` / `NativeAssetsManifest.json` 构建校验。
- **画质与着色器**：`simple_live_app/lib/modules/live_room/player/windows_video_quality.dart` 与 `simple_live_app/lib/services/windows_shader_assets.dart`，包含 `simple_live_app/assets/shaders/FSRCNNX_x2_8-0-4-1.glsl`、`ewa_lanczossharp` / `spline36`、`deband=yes`、`hdr-compute-peak=yes`、物理 FBO 尺寸计算 `computeOutputSize`、音频 `wasapi`（`audio-exclusive=no`、`audio-buffer=0.5`）及丢帧自动降级/恢复。
- **缓冲与纹理采样**：默认 `playerBufferSize = 256`（MB）、`cacheSecs = 30`、稳态 `cachePauseWait = '0.8'`；`simple_live_app/lib/modules/live_room/player/video_filter_quality.dart` 返回 `FilterQuality.medium`；`simple_live_app/lib/app/sites.dart` 中仅 Windows 启用 `DouyinSite(strictQuality: true)`。

### 3. Android 专属基线（严禁影响 Windows）

- **渲染安全红线**：
  - `simple_live_app/android/app/src/main/AndroidManifest.xml` 必须保留 `io.flutter.embedding.android.EnableImpeller=false`（使用 Skia OpenGL ES，匹配 `libmpv` 上下文，避免 Vulkan / Adreno UBWC 花屏）。
  - `simple_live_app/lib/modules/live_room/player/video_filter_quality.dart` 对非 Windows 固定返回 `FilterQuality.low`（双线性采样，禁止 `medium` 触发外部 `SurfaceTexture` mipmap 花屏）。
- **轻量 GLES 与音频共存配置**：
  - `simple_live_app/lib/modules/live_room/player/mobile_video_quality.dart` 对 Android 使用单通道 GLES 参数（`bilinear`、`fbo-format=rgba8`、`dither=no`、`dither-depth=no`、`deband=no`、`hdr-compute-peak=no`、`audio-buffer=0.3`）及 `ao=audiotrack,opensles`，不主动独占系统音频焦点。
- **Android 缓冲、池化与生命周期**：
  - 默认 `playerBufferSize = 64`（MB）、`cacheSecs` 按网络分档（WiFi `15` / 蜂窝 `10` / 弱网 `8`）、`cachePauseWait`（`firstFrame='0.3'` / `startup='1.5'` / `steady='1.0'|'1.2'|'1.5'` / `adaptive='2'`）；`simple_live_app/lib/app/sites.dart` 使用 `DouyinSite(strictQuality: false)`。
  - `simple_live_app/lib/modules/live_room/player/player_pool.dart` 负责移动端播放器热复用与状态重置；异常句柄通过 `player_controller.dart` 的 `markPoolEntryTainted()` 禁止回池；`simple_live_app/lib/main.dart` 在 `AppLifecycleState.detached` 清理 `PlayerPool.instance.clear()`，并保持图片缓存上限（`500` 张 / `64 MiB`）。
  - 全屏使用 `SystemUiMode.immersiveSticky`；后台播放服务见 `simple_live_app/android/app/src/main/kotlin/com/xycz/simple_live/MainActivity.kt` 与 `MediaPlaybackForegroundService.kt`（包名 `com.xycz.simple_live.plus`）；进入后台（非小窗、未关房/下播）自动暂停弹幕 WebSocket，返回前台自动重连。

---

## 三、性能与稳定性保护

### 核心保护对象

以下能力属于高敏受保护路径，任何修改都不得削弱：

1. 直播间加载速度及首帧显示速度（含 `RoomStartupCache` 预取、并行请求去重与 `firstFrame` 轻探针阶段）。
2. 抖音、虎牙、斗鱼、B 站直播间解析与房间页兜底。
3. 直播流获取、有效地址刷新、备用线路优选（`StreamRouteProber` + `PlaybackRouteHistory`）及用户手动清晰度选择。
4. 播放器初始化（含 `PlayerPool` 复用）、有界视频缓冲、硬件解码及纹理渲染。
5. 断流检测（`NativePlaybackEvents` + `PlaybackDiagnostics`）、指数退避重连及备线切换。
6. 长时间播放稳定性、动画/图片资源释放与内存上限控制。
7. 音视频输出（`audiotrack,opensles` / `wasapi`）及多应用音频共存。
8. 全屏切换、主播/房间切换及前后台恢复（含后台听播切回画面恢复）。

### 关键底层约束与禁止行为

- **`libmpv probesize` 约束**：`libmpv` 强制要求 `demuxer-lavf-probesize >= 32` 且拒绝 `'0'`；`PlayerProfile.firstFrame` 使用 `'524288'`（`analyzeduration='1.5'`），其余阶段与 `PlayerPool` 重置必须恢复为 `PlayerProfile.defaultDemuxerLavfProbesize`（`'5000000'`）。
- **重连退避边界**：保持 `PlaybackSession.maxConsecutiveRecoveryFailures = 5` 与有限退避序列（`500ms` / `1s` / `2s`），禁止改为无限重试。
- **禁止以下退化行为**：
  - 无意义增加后台轮询、独立线程或重复网络请求；
  - 绕过单次初始化或复用池导致重复创建播放器 / 泄露纹理句柄；
  - 无限重试、无上限缓存、或退出房间后未释放弹幕/定时器和原生事件监听；
  - 未经实测擅自改动缓冲、超时、并发或解码参数；
  - 为追求表面功能而降低原有起播速度、断流恢复率或长时稳定性。

---

## 四、新功能开发流程

每次接到开发任务，按以下 8 步依次推进：

1. **核查现场**：先检查 `git status`、当前分支与未提交改动，了解受影响的目录与已有工作。
2. **定位代码**：按需阅读对应模块、设置及平台代码，明确边界后再动手。
3. **跨端评估**：明确本次修改是否触及 Windows、Android 或 `simple_live_core` / 共享服务层。
4. **最小改动**：严格围绕需求本身实施最小改动，禁止顺手重构无关代码或调整无关交互。
5. **独立后集成**：先编写独立的业务/工具模块及单测，再接入现有控制器或页面。
6. **保持兼容**：保留原有配置键解析、公共接口签名与未变更功能行为。
7. **双端与针对性回归**：运行对应静态分析、单元/集成测试与平台验证（共享代码变更必须验证双端）。
8. **交付前复核 Diff**：检查 `git status` 与 `git diff`，确认没有修改无关文件或遗留临时文件。

> **高风险熔断**：如果任务需要修改核心播放器、解码参数、重连状态机、`PlayerPool`、`PlayerProfile`、`media_kit_video.cmake` 或 `AndroidManifest.xml` 等高风险基线，**必须先向用户说明风险与替代方案，获得确认后再实施**。

---

## 五、功能删除与配置兼容

1. **全链路清理**：删除功能或设置项时，必须同步清理 UI 页面（如 `simple_live_app/lib/modules/settings/play_settings_page.dart`）、存储键（`simple_live_app/lib/services/local_storage_service.dart`）、控制器字段与方法（`simple_live_app/lib/app/controller/app_settings_controller.dart`）、底层消费点及对应测试用例。
2. **旧配置安全兼容**：Hive `localstorage` 中历史版本遗留的配置键必须可被安全忽略（不读取即不影响逻辑），禁止因旧值存在导致启动崩溃或行为回退。
3. **禁止死灰复燃**：已删除的设置项和功能不得通过默认值回退、WebDAV 同步恢复或隐式开关重新生效，也不得留下孤立代码和无效状态。
4. **已清理的 Android 历史开关记录**（不得擅自恢复）：
   - `PerformanceMode`（性能模式及设备分级限频，固定采用设备最高性能能力）
   - `BackgroundPauseDanmaku`（后台停播暂停弹幕开关，固定后台自动暂停弹幕 WebSocket、回前台自动重连）
   - `WeakNetworkAutoDowngrade`（弱网自动降档开关与自动降清晰度策略，保持用户手选清晰度；历史键 `AutoDowngradeQuality` 同样保持忽略）

---

## 六、强制回归测试

**不得只以编译通过作为开发或修复完成的标准。所有未在实机执行的项目，必须在交付报告中明确标注为「未验证」，严禁编造测试结果。**

### 基础静态与自动化回归（每次代码变更后必跑）

```powershell
# simple_live_app（工作目录 simple_live_app）
flutter analyze --no-pub --no-fatal-infos
flutter test --no-pub

# simple_live_core（工作目录 simple_live_core，改动或受影响时）
dart analyze
# 离线单测（simple_live_core_test.dart 为在线集成示例，不纳入离线回归）
```

### Windows 强制回归清单（Windows 或共享层变更时）

- Windows x64 Release 编译与安装包构建（见 [docs/agents/build-targets.md](docs/agents/build-targets.md)）。
- 抖音、B 站、虎牙、斗鱼直播间加载与播放。
- 主播/房间切换与全屏切换。
- 断流检测、自动重连与备用线路切换。
- 长时间运行及内存/句柄占用稳定性。
- 多应用音频共存（`wasapi` 非独占模式）。

### Android 强制回归清单（Android 或共享层变更时）

- Android `arm64-v8a` Release APK 分包编译及包内 ABI / `apksigner` 校验（见 [docs/agents/build-targets.md](docs/agents/build-targets.md)）。
- 抖音、B 站、虎牙、斗鱼直播间加载与播放。
- 硬件解码（MediaCodec）与渲染兼容性（无花屏/黑屏、`EnableImpeller=false` + `FilterQuality.low`）。
- 前后台切换（弹幕自动暂停与恢复、视频/音频后台策略、回前台无黑屏）。
- 全屏切换（`immersiveSticky`）与进出房间播放器池释放/复用。
- 断流重连、备线切换与长时间运行稳定性。

> 公共模块（`simple_live_core`、`live_room_controller.dart`、`player_controller.dart`、`player_profile.dart` 等）发生变更时，**Windows 与 Android 两端清单都必须执行回归**。

---

## 七、性能基线与变更记录

### 1. 当前环境与依赖基线（核验于 `2026-12-08`）

| 项目 | 当前固定值 / 来源 |
| --- | --- |
| 应用版本 | `2.0.25+28089`（`simple_live_app/pubspec.yaml`） |
| 核心库版本 | `simple_live_core 1.0.3`（`simple_live_core/pubspec.yaml`） |
| Flutter / Dart SDK | Flutter `3.47.5` (`stable`) / Dart `3.13.4` |
| Android 工具链 | Gradle `8.14.3` / AGP `8.11.1` / Kotlin `2.2.20` |
| 核心依赖（`pubspec.lock`） | `media_kit 1.2.6 [path]`、`media_kit_video 2.0.1 [path]`、`media_kit_libs_video 1.0.7`、`media_kit_libs_windows_video 1.0.11`、`media_kit_libs_android_video 1.3.8`、`dio 5.11.1`、`dio_http2_adapter 2.9.0`、`get 4.7.3`、`hive 2.2.3`、`web_socket_channel 3.0.3`、`flutter_inappwebview 6.1.5`、`flutter_inappwebview_windows 0.6.0 [path]`、`dart_quickjs 1.0.0 [git]`、`window_manager 0.5.2`、`wakelock_plus 1.5.2`、`floating 6.0.0` |
| Windows 播放基线 | `libmpv-2.dll` (`mpv-dev-x86_64-20261111`)、`bufferSize=256MB`、`cache-secs=30`、FSRCNNX 超分、`wasapi` |
| Android 播放基线 | `app-arm64-v8a-release.apk` (`47.87 MB`)、`EnableImpeller=false`、`FilterQuality.low`、`bufferSize=64MB`、`cache-secs=15/10/8`、`audiotrack,opensles`、`PlayerPool` |

### 2. 已实测可复现指标与待采集真机基线

> 注：历史桌面基线采样细节另见 [docs/superpowers/2026-11-07-performance-verification.md](docs/superpowers/2026-11-07-performance-verification.md)。下表严格区分「已验证事实」与「待实机采集基线」：

| 指标项 | 当前基线 / 记录状态 | 采集条件与说明 |
| --- | --- | --- |
| `simple_live_app` 自动化测试 | `865 passed, 4 skipped, 0 failed`（`flutter analyze` 0 errors） | `2026-12-08` `flutter test --no-pub` |
| `simple_live_core` 离线单测 | `156 passed, 0 failed`（`dart analyze` 0 errors） | `2026-12-08` 排除在线集成测试后全量通过 |
| Android `libmpv` 参数实时流探针 | 四平台 `4/4` 通过，首进度耗时 抖音 `313ms` / B站 `630ms` / 虎牙 `316ms` / 斗鱼 `320ms`（`probesizeErrors=0`，含复用池重置、弹幕停启与故障切线） | `2026-12-08` 本机无头 `vo=null` 运行 Android `PlayerProfile` + `MobileVideoQuality` |
| 首次启动时间 | **待实机统一采样并回填** | 需在目标 Windows / Android 真机以 Release 包体测量 |
| 直播列表加载时间 | **待实机统一采样并回填** | 需在目标网络环境实测首页推荐/关注刷新耗时 |
| 进入直播间可见首帧时间 | **待实机统一采样并回填** | 需通过真机 `StartupTraceRecorder` / 实机录屏对比（区分上表无头首进度） |
| 主播 / 房间切换耗时 | **待实机统一采样并回填** | 含 `PlayerPool` 热复用路径与纹理重建耗时 |
| 长时间播放稳定性 | **待实机统一采样并回填** | 建议至少连续播放 2 小时及多次前后台/全屏切换 |
| CPU / 内存（RSS）占用 | **待实机统一采样并回填** | 需区分 Windows GPU/ANGLE 路径与 Android MediaCodec 真机表现 |

### 3. 退化处理原则

- 每次涉及播放、网络、UI 刷新或启动链路的改动，完成后均应在同条件下对比改动前后的加载耗时、测试通过率及资源表现，并将新测得的真实基线更新至上表与提交说明。
- 一旦发现明显性能退化、首帧变慢、播放成功率下降或跨端新故障，**必须优先定位修复或回退本次改动**，不得将隐患带入后续开发。

---

## 八、代码修改纪律与交付要求

1. **禁止未授权大重构**：严禁超出任务范围重排目录、重命名核心类或重写现有流程。
2. **禁止擅改依赖与构建**：不得随意改动 `pubspec.yaml`、`pubspec.lock`、Gradle/NDK/CMake/SDK 版本。
3. **禁止删除不理解的代码**：若某段平台兼容或生命周期逻辑的用途尚不明确，先查明历史提交与测试再作决定。
4. **禁止修改无关文件**：保持 `git diff` 聚焦当前任务，不格式化无关文件、不遗留临时脚本或构建垃圾在仓库内。
5. **禁止擅自改动 UI 与交互**：非需求明确指定，不增加新设置开关、不改变现有主题、布局与操作习惯。
6. **禁止编造结果与吞异常**：绝不虚报测试/实机通过；绝不为“凑编译通过”吞掉异常、删除断言或放宽校验。
7. **禁止覆盖未提交改动**：动手前先确认工作区现状，保留用户所有本地修改。
8. **交付必填四要素**：每次任务结束必须清晰说明——**修改文件列表、修改原因、影响范围（含 Windows/Android 双端影响）、实际测试与验证结果（未验证项显式标注）**。

---

## 九、Git 版本管理与安全发布流程

1. **独立功能分支开发**：每次新功能或专项修复必须从当前已验证稳定基线（当前为 `tag27` / `8287604`）切出独立分支（如 `feat/<topic>`、`fix/<topic>`），禁止直接在主分支或历史发布标签上堆叠未验证改动。
2. **开发前核对基线状态**：开始修改前核对当前分支、工作区 `git status`、`git stash list` 与最近稳定 Tag，确认回退锚点清晰且不误覆盖既有工作。
3. **开发中严格限域**：保持修改仅覆盖任务涉及模块；禁止顺手改动无关目录或切换依赖锁状态。
4. **提交前全量复核 Diff**：先检查 `git status --short`、`git diff --stat` 及具体 `git diff`，确认无调试临时文件、`key.properties` / 证书 / `.hive` 等敏感或运行产物误入跟踪。
5. **双端回归后再合并主分支**：所有受影响平台（公共核心变动需同时验证 Windows 与 Android）通过静态检查、自动化测试与编译/实机核查后，才允许合并至主分支，并同步更新 [CHANGELOG.md](CHANGELOG.md)。
6. **重大稳定版本打 Tag**：双端均完成验收的里程碑版本须创建 Git Tag（如 `tag28` / `v2.x.y`）并记录完整提交 Hash 与验证范围，确保后续可随时精确检出或回滚。
7. **安全回退优先非破坏手段**：发现严重退化或故障时，已推送提交优先使用 `git revert <commit>` 生成反向提交，或基于稳定 Tag（如 `tag27`、`tag26`、`tag25`）新建修复/恢复分支处理，保留事故排查历史。
8. **破坏性 Git 命令红线**：**未经用户明确同意，严禁执行** `git init`、`git reset --hard`、`git clean -fd` / `-fdx`、`git checkout -- .`、`git restore .`、`git push --force`（含 `--force-with-lease`）及删除未合并分支、Tag 或 Stash。
