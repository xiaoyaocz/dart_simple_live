<p align="center"><img width="128" src="assets/logo.png" alt="Simple Live 图标"></p>

<h1 align="center">Simple Live</h1>

<p align="center">简简单单看直播 · 支持哔哩哔哩、虎牙、斗鱼、抖音</p>

<p align="center"><small>一个重度直播用户维护的多端聚合直播客户端 · 基于持续验证的稳定播放基线演进</small></p>

<p align="center">
  <a href="https://github.com/xiaofeng3539/dart_simple_live/releases">GitHub Releases</a> ·
  <a href="ARCHITECTURE.md">架构说明</a> ·
  <a href="BUILD.md">构建指南</a> ·
  <a href="CHANGELOG.md">版本记录</a> ·
  <a href="AGENTS.md">开发规范</a> ·
  <a href="LICENSE">开源许可</a>
</p>

![浅色模式](assets/screenshot_light.jpg)

![深色模式](assets/screenshot_dark.jpg)

## 主要功能

- **多平台浏览与分类：** 支持哔哩哔哩、虎牙、斗鱼、抖音的推荐列表与分区浏览，管理关注主播（按游戏与直播分区分组）及观看历史。
- **网页搜索与直播识别：** 在应用内打开各平台网页进行搜索，识别到可播放直播间地址时提供跳转到内置播放器的提示与入口（普通搜索页不会误触发）。
- **直播播放与多画面：** 支持清晰度与 CDN 备用线路优选/切换、实时弹幕与关键词/用户屏蔽、累积延迟自动追帧、断流检测与指数退避重连，以及同屏多画面观看。
- **桌面端专属体验（Windows）：** 支持窗口材质与边框样式、系统托盘、播放器快捷键与滚轮调节、`libmpv` + ANGLE 零拷贝渲染、FSRCNNX 超分着色器，以及应用内直播间分享窗（复制链接 / 二维码 / 手动调用系统分享）。
- **移动端专属体验（Android）：** 支持画中画（PiP）、小窗播放、后台媒体前景服务听播、自动暂停/重连后台弹幕连接、多应用音频共存，以及基于 `PlayerPool` 的播放器热复用。
- **账号、链接解析与同步：** 提供哔哩哔哩及抖音登录支持；解析剪贴板或手动输入的直播间链接；支持局域网同步、房间号远程同步、扫码加入以及 WebDAV 备份/恢复。

> 直播网站接口、页面结构与媒体流地址均由各平台提供，平台策略或网络限制可能影响个别功能。远程房间同步依赖公共服务，局域网同步需设备处于同一可互访网络。

## 平台与交付产物

| 平台 | 交付产物 | 当前版本 / 说明 |
| --- | --- | --- |
| Windows x64 | **EXE 安装包**（`SimpleLive-Plus-<version>-windows-x64-setup.exe`） | 应用版本 `2.0.25+28089`（最新稳定 Git Tag `tag27` / `8287604`），内置 `libmpv` v0.42.0+、QuickJS 与安装包校验器 |
| Android `arm64-v8a`（v8） | **单架构分包 APK**（`app-arm64-v8a-release.apk`） | 包名 `com.xycz.simple_live.plus`，扫码功能需相机权限 |
| iOS / macOS / Linux | 源码工程 | 仓库保留对应 Flutter 工程，当前不作为默认打包发布目标 |
| Android TV / CLI | 独立子项目源码 | 位于 `simple_live_tv_app/` 与 `simple_live_console/`，当前不作为默认打包目标 |

> 按项目规范（见 [BUILD.md](BUILD.md) 与 [docs/agents/build-targets.md](docs/agents/build-targets.md)），日常仅构建与发布 **Windows x64 EXE 安装包**与 **Android `arm64-v8a` APK**。

## 运行环境、安装与源码启动

### 1. 基础环境要求

- **Flutter / Dart SDK：** Flutter `3.47.5`（`stable`）/ Dart `3.13.4`（`simple_live_core` 要求 Dart `>=3.10.0`）
- **Windows 编译环境：** Windows 10/11 x64、Visual Studio（MSVC C++17 桌面开发工作负载）、CMake `>=3.14`、.NET Framework 4.0 x64 `csc.exe`（安装包打包需要）
- **Android 编译环境：** JDK `21`（OpenJDK 21 LTS）、Gradle `8.14.3`、AGP `8.11.1`、Kotlin `2.2.20`、Android SDK（platforms 34–37、Build-Tools `36.0.0`、NDK `28.2.13676358`）

### 2. 开发模式启动（`simple_live_app`）

```powershell
Set-Location simple_live_app
flutter pub get

# 启动 Windows 桌面端调试运行
flutter run -d windows

# 连接 Android arm64 真机后启动调试运行
flutter run
```

> 本地依赖锁与覆盖包说明：`simple_live_app/pubspec.yaml` 锁定了 `packages/media_kit`（`1.2.6`）、`packages/media_kit_video`（`2.0.1`）与 `packages/flutter_inappwebview_windows`（`0.6.0`）本地覆盖路径，请勿擅自移除。

### 3. 正式构建与打包

发布包构建、Android 签名配置（`simple_live_app/android/key.properties`）及成品核验流程，请直接查阅 [BUILD.md](BUILD.md)。

## 项目结构与文档导航

### 工程目录

- `simple_live_core/`：核心业务库，封装四大直播平台接口、播放地址提取、弹幕协议与 JS 签名执行。
- `simple_live_app/`：主 Flutter 客户端（Windows 与 Android），包含播放调度、断流恢复、UI 页面与双端原生胶水层。
- `simple_live_tv_app/`：独立 Android TV Flutter 工程（共用 `simple_live_core`）。
- `simple_live_console/`：核心库命令行验证示例工程。

### 核心管理与技术文档

- [AGENTS.md](AGENTS.md)：AI 编程永久规范、稳定性保护红线、Git 工作流与强制回归清单。
- [ARCHITECTURE.md](ARCHITECTURE.md)：工程分层、核心播放与断流恢复链路及 Windows/Android 双端隔离对照。
- [BUILD.md](BUILD.md)：编译工具链、Windows EXE 安装器打包、`arm64-v8a` APK 构建与发布核验步骤。
- [CHANGELOG.md](CHANGELOG.md)：按版本与里程碑记录的功能更新、提交 Hash 与验证状态。
- [GLOSSARY.md](GLOSSARY.md)：全仓统一的领域术语定义（`docs/agents/domain.md`）。

## 支持开发

如果这个项目对你有帮助，可以自愿使用以下微信收款码支持开发。捐款不影响软件功能或问题反馈。

<p align="center"><img width="208" src="assets/donate_wechat_qr.png" alt="微信捐款码"></p>

## 参考与致谢

本项目基于 [AllLive](https://github.com/xiaoyaocz/AllLive) 等开源项目及公开资料开发。相关参考包括 [dart_tars_protocol](https://github.com/xiaoyaocz/dart_tars_protocol.git)、[real-url](https://github.com/wbt5/real-url)、[Bilibili-Live-API](https://github.com/lovelyyoshino/Bilibili-Live-API)、[danmaku](https://github.com/IsoaSFlus/danmaku)、[huya-danmu](https://github.com/BacooTang/huya-danmu)、[Tars](https://github.com/TarsCloud/Tars)、[douyin-live](https://github.com/YunzhiYike/douyin-live) 和 [Tiktok_Signature](https://github.com/5ime/Tiktok_Signature)。感谢原作者与贡献者。

## 声明

本项目用于学习和交流。直播内容、平台账号与相关服务由各平台提供；请遵守对应平台规则及当地法律法规。如果项目内容涉及您的合法权益，请联系维护者处理。
