<p align="center">
  <img src="assets/logo.png" width="96" height="96" alt="Simple Live 图标">
</p>

<h1 align="center">Simple Live</h1>

<p align="center">在一个应用里浏览、关注和观看哔哩哔哩、虎牙、斗鱼和抖音直播。</p>

<p align="center"><strong>🖥️ Windows x64</strong> · <strong>📱 Android arm64-v8a</strong></p>

<p align="center">
  <a href="#下载安装">下载安装</a> ·
  <a href="#界面展示">界面展示</a> ·
  <a href="CHANGELOG.md">更新日志</a> ·
  <a href="https://github.com/xiaofeng3539/dart_simple_live/issues">问题反馈</a>
</p>

## 目录

- [功能特性](#功能特性) · [平台支持](#平台支持) · [界面展示](#界面展示)
- [下载安装](#下载安装) · [使用指南](#使用指南)
- [技术架构](#技术架构) · [编译指南](#编译指南) · [更新与反馈](#更新与反馈)
- [支持开发](#支持开发) · [作者与许可](#作者与许可)

## 功能特性

| 功能 | 说明 |
| --- | --- |
| 发现直播 | 按平台浏览推荐和分区。在应用内打开平台网页搜索，识别直播间后可切换到内置播放器。已知直播链接可直接粘贴到「链接解析」。 |
| 关注与历史 | 在直播间关注主播，在关注页按游戏或直播分区查看，并筛选「全部」「直播中」「未开播」。从观看记录回到去过的直播间。 |
| 直播观看 | 支持全屏、手动选择清晰度和线路、自动追帧、断流重连和备用线路切换。可用画质和线路由直播平台提供。 |
| 弹幕互动 | 在聊天区或视频上查看实时弹幕和平台表情，按关键词或用户屏蔽消息。发送弹幕需满足相应平台的登录及发言要求。 |
| 账号与同步 | 「账号管理」提供哔哩哔哩和抖音登录入口。支持局域网同步、房间号远程同步和 WebDAV 备份与恢复，Android 上可以扫码加入同步。 |

直播、登录和弹幕依赖各平台服务与当前网络。远程房间同步依赖公共服务，局域网同步要求设备能相互访问。

## 平台支持

| 正式支持 | 当前源码中的平台特性 | 安装包 |
| --- | --- | --- |
| **Windows x64** | 桌面小窗、系统托盘、快捷键和滚轮调音量，支持窗口材质、可选 FSRCNNX 超分增强、两画面或四画面同屏，以及应用内分享链接和二维码。 | `.exe` |
| **Android `arm64-v8a`** | 触屏操作、沉浸式全屏、系统画中画小窗、后台听播和扫码同步。画中画与后台播放受系统和设备设置影响。 | `.apk` |

正式支持范围仅为上表两端。iOS、macOS、Linux 和 Android TV 暂无正式发行支持。Android 插帧仍处于可行性验证阶段，未进入正式 APK。

## 界面展示

**Windows · 首页推荐**

![Windows 深色主题首页，显示四个平台入口和直播推荐卡片](assets/screenshots/windows-home.png)

<details>
<summary>查看更多 Windows 界面</summary>

**关注与分区筛选**

![Windows 关注页，按游戏分组并筛选直播中的主播](assets/screenshots/windows-follow.png)

**多画面同屏**

![Windows 多画面模式，同时播放两个直播间](assets/screenshots/windows-multiview.png)

**搜索直播**

![Windows 搜索入口，可选择四个直播平台](assets/screenshots/windows-search.png)

</details>

## 下载安装

[GitHub Releases](https://github.com/xiaofeng3539/dart_simple_live/releases) 提供发布说明和可用附件。最新发布记录 [`tag27`](https://github.com/xiaofeng3539/dart_simple_live/releases/tag/tag27) 暂未上传安装包。以下历史附件来自同一仓库，部分功能或界面可能与上面的当前源码说明不同。

| 平台 | 可下载附件 |
| --- | --- |
| Windows x64 | [下载安装器 · `tag26`](https://github.com/xiaofeng3539/dart_simple_live/releases/download/tag26/SimpleLive-2.0.25-windows-x64-installer.exe) |
| Android `arm64-v8a` | [下载 APK · `v2.0.8` 发布页附件（文件版本 2.0.10）](https://github.com/xiaofeng3539/dart_simple_live/releases/download/v2.0.8/SimpleLive-2.0.10-arm64-v8a.apk) |

### Windows

下载 `.exe` 后运行，按安装向导操作，完成后打开 Simple Live。升级前请先退出正在运行的客户端。网页搜索和网页登录使用 WebView2 Runtime。

### Android

在支持 `arm64-v8a` 的设备上打开下载的 APK，按提示安装。如果系统要求授权，只需允许打开该 APK 的浏览器或文件管理器安装应用。需要扫码时再授予相机权限。覆盖安装要求包名、签名相符，且系统允许目标版本安装。

如需使用当前仓库源码，可按下方指南构建。

## 使用指南

1. **首次启动**：阅读应用内声明。从「首页」选择平台进入推荐列表，或从「分类」挑选分区。
2. **进入直播间**：点选直播卡片开始观看。也可点搜索按钮选择平台，或在「我的」中打开「链接解析」并粘贴房间链接。
3. **关注主播**：在直播间选择「关注主播」，以后可从「关注」页按开播状态或分区查找。
4. **调整观看设置**：用播放器控制栏切换可用画质、线路或全屏。通用偏好在「我的」中的「外观设置」「直播设置」和「弹幕设置」调整。

## 技术架构

| 模块 | 实现 |
| --- | --- |
| [`simple_live_app/`](simple_live_app/) | Flutter 和 Dart 客户端。使用 GetX 管理状态与路由，Hive 保存本地设置、关注和观看记录，`flutter_inappwebview` 承载应用内网页。 |
| [`simple_live_core/`](simple_live_core/) | 共用的 Dart 核心库。通过 Dio 和 `dio_http2_adapter` 请求平台接口，使用 WebSocket 接收弹幕，并用 `dart_quickjs` 执行部分平台的签名脚本。 |
| 播放与渲染 | 两端共用 `media_kit` 和 `libmpv`。Windows 使用 ANGLE 与 WASAPI，Android 使用 Skia OpenGL ES 并按设备能力使用硬件解码。 |

更完整的模块关系和平台差异见 [ARCHITECTURE.md](ARCHITECTURE.md)，播放术语见 [GLOSSARY.md](GLOSSARY.md)。Android TV 与命令行示例是仓库中的独立工程。

## 编译指南

主应用源码版本为 `2.0.25+28089`。构建基线为 **Flutter 3.47.5（stable）和 Dart 3.13.4**。下列命令从仓库根目录运行。依赖安装会读取项目已有的本地覆盖包，发布目标见 [构建目标约定](docs/agents/build-targets.md)。

### Windows x64

安装带「使用 C++ 的桌面开发」工作负载的 Visual Studio，以及 Windows SDK。项目要求 CMake `3.14+`，安装器脚本使用 .NET Framework 的 x64 `csc.exe`。

```powershell
Set-Location simple_live_app
flutter pub get
flutter build windows --release

Set-Location ..
New-Item -ItemType Directory -Force -Path dist/release-windows | Out-Null
powershell -ExecutionPolicy Bypass -File simple_live_app/windows/packaging/exe/build_installer.ps1 `
  -ReleaseDirectory simple_live_app/build/windows/x64/runner/Release `
  -OutputFile dist/release-windows/SimpleLive-Plus-2.0.25-windows-x64-setup.exe
```

Windows 调试可在 `simple_live_app/` 下运行 `flutter run -d windows`。打包核验和中间文件清理见 [BUILD.md](BUILD.md)。

### Android arm64-v8a

使用 JDK 21 和 Android SDK。仓库固定 Gradle `8.14.3`、AGP `8.11.1`、Kotlin `2.2.20`。SDK 和 NDK 版本由 Flutter 配置提供，已验证的 SDK 组件见 [BUILD.md](BUILD.md)。

按构建指南配置本机 SDK 路径和 `simple_live_app/android/key.properties`。Release 构建需要自己的签名证书。

```powershell
Set-Location simple_live_app
flutter pub get
flutter build apk --release --split-per-abi --target-platform android-arm64
```

产物路径为 `simple_live_app/build/app/outputs/flutter-apk/app-arm64-v8a-release.apk`。发布前的静态分析、回归、ABI 和签名校验见 [BUILD.md](BUILD.md) 与 [AGENTS.md](AGENTS.md)。

## 更新与反馈

- **更新日志**见 [CHANGELOG.md](CHANGELOG.md)，包含版本改动、对应提交和验证状态。
- **问题反馈**请提交到 [GitHub Issues](https://github.com/xiaofeng3539/dart_simple_live/issues)。请附系统版本、应用版本、直播平台、复现步骤，以及已移除敏感信息的截图或日志。播放问题可附公开直播间链接或房间号。

## 支持开发

如果这个项目对你有帮助，可以自愿使用以下微信收款码支持开发。捐款不影响软件功能或问题反馈。

<p align="center"><img src="assets/donate_wechat_qr.png" width="208" height="208" alt="微信收款码"></p>

## 作者与许可

当前仓库由潇风风（`xiaofeng3539`）维护。上游 Simple Live 由 `xiaoyaocz` 开发。项目采用 [GNU GPL v3](LICENSE)。[上游仓库](https://github.com/xiaoyaocz/dart_simple_live)

项目参考了 [AllLive](https://github.com/xiaoyaocz/AllLive)、[dart_tars_protocol](https://github.com/xiaoyaocz/dart_tars_protocol.git)、[real-url](https://github.com/wbt5/real-url)、[Bilibili-Live-API](https://github.com/lovelyyoshino/Bilibili-Live-API)、[danmaku](https://github.com/IsoaSFlus/danmaku)、[huya-danmu](https://github.com/BacooTang/huya-danmu)、[Tars](https://github.com/TarsCloud/Tars)、[douyin-live](https://github.com/YunzhiYike/douyin-live) 和 [Tiktok_Signature](https://github.com/5ime/Tiktok_Signature)。感谢原作者与贡献者。

本项目用于学习和交流。直播内容、账号及相关服务由各平台提供，请遵守平台规则及当地法律法规。若涉及您的合法权益，请联系维护者。
