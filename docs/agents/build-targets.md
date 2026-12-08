# 构建与打包目标限制

本项目执行编译或打包时，仅构建以下两类发布产物：

1. **Windows x64 EXE 安装包**
   - Release 编译：`flutter build windows --release`（工作目录 `simple_live_app`）
   - EXE 打包：`simple_live_app/windows/packaging/exe/build_installer.ps1 -ReleaseDirectory simple_live_app/build/windows/x64/runner/Release -OutputFile <dist_dir>/SimpleLive-Plus-<version>-windows-x64-setup.exe`
   - 打包完成后清理同目录下的 `.version.cs`、`.payload.zip`、`.payload.sha256` 中间文件。

2. **Android `arm64-v8a`（v8）APK**
   - 分包编译：`flutter build apk --release --split-per-abi --target-platform android-arm64`（工作目录 `simple_live_app`）
   - 产物路径：`simple_live_app/build/app/outputs/flutter-apk/app-arm64-v8a-release.apk`
   - 必须保留 `--split-per-abi`，确保仅产出 `arm64-v8a` 单架构 APK，而非包含多架构的通用包。

## 排除项

除非用户在当次请求中明确指定，否则不得构建或打包其他任何平台、架构、安装包格式或子应用（包括但不限于：通用/多架构 APK、`armeabi-v7a`、`x86_64`、AAB、Windows MSIX、Windows ZIP 便携包、macOS、Linux、iOS、`simple_live_tv_app`、`simple_live_console`）。
