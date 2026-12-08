# Simple Live 构建与打包指南（BUILD.md）

> **发布产物强制约定（同步 [docs/agents/build-targets.md](docs/agents/build-targets.md)）：**
> 常规编译与发布仅构建以下两类目标产物——
> 1. **Windows x64 EXE 安装包**
> 2. **Android `arm64-v8a`（v8）单架构 APK**
>
> 除非用户当次明确指定，否则**不得构建**通用/多架构 APK、`armeabi-v7a`、`x86_64`、AAB、Windows MSIX、Windows ZIP 便携包或其他平台/子应用。

---

## 一、已验证构建环境与依赖基线

以下环境经实机编译校验（核验于 `2026-12-08`）：

| 组件 | 已验证版本 / 路径说明 |
| --- | --- |
| **Flutter SDK / Dart** | Flutter `3.47.5`（`stable`）/ Dart `3.13.4` |
| **Windows 工具链** | Visual Studio（MSVC C++17 桌面开发工具 + `/utf-8` 支持）、CMake `>=3.14`、.NET Framework 4.0 x64 `csc.exe`（位于 `%WINDIR%\Microsoft.NET\Framework64\v4.0.30319\csc.exe`） |
| **Android JDK** | Microsoft OpenJDK `21.0.12.1` LTS（JDK 21） |
| **Android 构建栈** | Gradle `8.14.3`（`gradle-wrapper.properties`）/ AGP `8.11.1` / Kotlin `2.2.20`（`settings.gradle.kts`） |
| **Android SDK** | SDK Platforms `android-34` ～ `android-37.0`、Build-Tools `36.0.0`（含 `apksigner.bat`）、NDK `28.2.13676358` |
| **锁定本地覆盖包** | `simple_live_app/pubspec.yaml` 中 `packages/media_kit`（`1.2.6`）、`packages/media_kit_video`（`2.0.1`）、`packages/flutter_inappwebview_windows`（`0.6.0`）严禁移除；`flutter_smart_dialog: 4.9.8+10` 等兼容版本保持固定 |

---

## 二、构建前静态分析与自动化测试

在生成任何发布产物前，必须在对应目录执行静态检查与单元测试（命令中的 Flutter/Dart 路径请按本机实际 SDK 路径调整，示例 SDK 为 `C:\Temp\simple_live_flutter_sdk`）：

```powershell
# 1. simple_live_app 静态分析与自动化测试
Set-Location E:\2\dart_simple_live-master\simple_live_app
flutter analyze --no-pub --no-fatal-infos
flutter test --no-pub

# 2. simple_live_core 静态分析与离线单元测试（simple_live_core 变动或受影响时必跑）
Set-Location E:\2\dart_simple_live-master\simple_live_core
dart analyze
$coreTests = Get-ChildItem test -Filter '*_test.dart' |
  Where-Object { $_.Name -ne 'simple_live_core_test.dart' } |
  ForEach-Object { "test/$($_.Name)" }
dart test @coreTests
```

---

## 三、Windows x64 Release 编译与 EXE 安装包打包

### 1. 编译 Windows x64 Release

```powershell
Set-Location E:\2\dart_simple_live-master\simple_live_app
flutter pub get
flutter build windows --release
```

**构建过程自动执行的底层校检：**
- `simple_live_app/windows/media_kit_video.cmake` 自动下载并 SHA-256 校验 `mpv-dev-x86_64-20261111-git-bcde6b93cc.7z`，并为 `media_kit_video 2.0.1` 注入 ANGLE / `d3d11-egl` 零拷贝与线程安全析构补丁。
- `simple_live_app/windows/CMakeLists.txt` 强制启用 `/utf-8`，配置 `permission_handler_windows_plugin` 协程兼容定义，并在安装阶段强校验 `dart_quickjs.dll` 与 `data/flutter_assets/NativeAssetsManifest.json`（同时剔除 `flutter test` 遗留的 `native_assets.json`）。

### 2. 打包 Windows x64 EXE 安装包

```powershell
Set-Location E:\2\dart_simple_live-master
New-Item -ItemType Directory -Force -Path dist/release-windows | Out-Null
powershell -ExecutionPolicy Bypass -File simple_live_app/windows/packaging/exe/build_installer.ps1 `
  -ReleaseDirectory simple_live_app/build/windows/x64/runner/Release `
  -OutputFile dist/release-windows/SimpleLive-Plus-2.0.25-windows-x64-setup.exe
```

**打包完成后的强制校验与清理：**
1. `build_installer.ps1` 会校验 `simple_live_app.exe` 文件版本与 `pubspec.yaml` 一致、校验 `dart_quickjs.dll` 为 PE32+ x64 且导出 `JS_NewRuntime` 符号。
2. 清理同输出目录下生成的中间文件，仅保留最终 `.exe` 安装包与核对后的 SHA-256：
   - `<OutputFile>.version.cs`
   - `<OutputFile>.payload.zip`
   - `<OutputFile>.payload.sha256`

---

## 四、Android `arm64-v8a` Release APK 编译与校验

### 1. 本机签名与环境配置（仅本机维护，严禁提交至 Git）

- 在 `simple_live_app/android/local.properties` 配置本机 `sdk.dir` 与 `flutter.sdk`（已被 `.gitignore` 忽略）。
- 在 `simple_live_app/android/key.properties` 配置正式发布签名信息（已被 `simple_live_app/android/.gitignore` 忽略，`build.gradle.kts` 的 `release` 构建类型强依赖该文件）：

```properties
storePassword=<keystore_password>
keyPassword=<key_password>
keyAlias=<key_alias>
storeFile=<path_to_jks_or_keystore>
```

> 若在部分 JDK 21 环境下遇到 `auto_orientation_v2` 插件的 `jvmTarget` 兼容性错误，可检查仓库内置的初始化脚本 `tools/android-build/jdk21-compat.init.gradle`（保持应用全局配置不变，仅做按需构建级兼容）。

### 2. 编译单架构 `arm64-v8a` Release APK

```powershell
Set-Location E:\2\dart_simple_live-master\simple_live_app
flutter pub get
flutter build apk --release --split-per-abi --target-platform android-arm64
```

- **唯一预期产物路径：** `simple_live_app/build/app/outputs/flutter-apk/app-arm64-v8a-release.apk`
- 必须保留 `--split-per-abi --target-platform android-arm64`，避免构建出包含多架构 `.so` 的通用包或 `armeabi-v7a` / `x86_64` 包体。

### 3. 包内 ABI 与签名验证

```powershell
$apk = 'E:\2\dart_simple_live-master\simple_live_app\build\app\outputs\flutter-apk\app-arm64-v8a-release.apk'
Add-Type -AssemblyName System.IO.Compression.FileSystem
$zip = [System.IO.Compression.ZipFile]::OpenRead($apk)
try {
  $zip.Entries | Where-Object { $_.FullName -like 'lib/*' } | ForEach-Object { $_.FullName }
} finally {
  $zip.Dispose()
}

# 确认仅存在 lib/arm64-v8a/（包含 libflutter.so、libmpv.so、libapp.so 等），无其他 ABI 目录
& 'D:\Tool\Android\sdk\build-tools\36.0.0\apksigner.bat' verify --verbose $apk
```

---

## 五、常见问题排查提示

1. **`native_assets.json` 导致安装包脚本或 CMake 失败**：先删除旧的测试残留并重新执行 `flutter build windows --release` 后再打安装器。
2. **`media_kit_video.cmake` 报 `Revalidate the Simple Live ANGLE patch`**：说明有人意外改动了 `simple_live_app/packages/media_kit_video`（当前补丁严格绑定 `2.0.1`），请立即还原。
3. **Android 端视频出现彩色条带花屏**：确认 `AndroidManifest.xml` 中 `io.flutter.embedding.android.EnableImpeller` 为 `false`，且 `video_filter_quality.dart` 对移动端返回 `FilterQuality.low`。
4. **切勿直接安装 `flutter_smart_dialog` 5.x**：`5.x` 使用独立 `material_ui`，与当前 Flutter Material 弹层不兼容（见 `simple_live_app/pubspec.yaml` 注释）。
