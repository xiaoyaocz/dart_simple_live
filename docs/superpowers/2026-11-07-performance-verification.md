# 2.0.12 底层性能改造与验收

日期：2026-11-07。对照源码：71afae77825f72fb1e2a40acbf55dccb8eea0355（2.0.11）。
本轮不改变画质选择、硬解选项、代理策略、账号与关注数据，也不自动提交或发布 GitHub。

## 已落地的改造

| 路线 | 改动 | 可重复验证的约束 |
| --- | --- | --- |
| 播放请求 | 四平台同房间在途详情合并；B站播放地址在途合并；斗鱼清晰度/CDN请求按签名参数区分 | 同键并发请求只执行一次；成功或失败后清键，后续刷新重新请求 |
| 预取交接 | B站预取仅消费一次，最多8项、30秒有效期；预取失败允许前台重试 | 不永久复用旧签名URL，不把推测性失败直接交给前台 |
| 原生开流 | 相同房间代次、线路、URL和请求头的重叠开流合并 | 不重复open；已完成后手动重试仍执行open |
| 视频与布局 | 同方向窗口缩放复用视频/聊天子树；播放器订阅幂等；系统恢复失败仍释放播放器 | 30次resize，视频与聊天均0次重新构造；视频/聊天重绘相互隔离 |
| 聊天 | 正常保留200条，翻历史最多1000条；系统消息共用上限 | 20000条消息压力测试仍保留最近1000条；既有同帧合并滚动继续通过 |
| 表情 | 房间级identity LRU最多512条；目录变化时失效；复用不可变解析结果 | 超容量淘汰；房间销毁清空；未知文本不丢失 |
| 滚动弹幕 | 入场布局结果复用于图片占位；滚动/固定/特殊弹幕共享1000条上限 | 分配paragraph和图片前拒绝超额项；clear后可重新接收 |
| 动图生命周期 | 手动暂停、TickerMode停用时解除ImageStream监听并释放帧；恢复时重新解析 | 暂停不继续动画，恢复不解除手动暂停；真实双帧GIF测试通过 |
| 异步生命周期 | 房间代次与source身份防旧回调；关闭先解绑；关闭/替换后握手不能复活；关闭取消自动退出兜底计时器 | 迟到握手成功/失败、旧source消息和关闭后的timer不再更新房间 |

未通过盲目禁用硬解或降低清晰度来掩盖卡顿。硬解兼容性、手机真实帧率与全屏切换体验仍须在真实设备上验证。

## 最终验证结果

- 应用完整测试：321项通过，日志 `E:/2/dart_simple_live-master/simple_live_app/build/performance-20261107/all-tests-final.log`。
- 核心离线测试：68项通过，日志 `E:/2/dart_simple_live-master/simple_live_core/build/performance-20261107/offline-final.log`。
- 核心在线接口测试：34项通过、2项失败，仍为B站getCategoryRooms（上游返回空结构）与抖音searchRooms（空列表），涉及方法本轮未修改；日志 `E:/2/dart_simple_live-master/simple_live_core/build/performance-20261107/online-final.log`。因此不声称核心全套全部通过。
- Windows Release编译、EXE安装器打包成功。修复中文源文件编码及VS 2026旧插件协程兼容编译问题，未修改缓存内插件源码。
- Android三架构Release编译成功，包名 `com.xycz.simple_live`，版本2.0.12，保留原签名。
- arm64版本码26012、arm32版本码25012、x64版本码28012。
- Android签名SHA256：`50c46e63d182f2ebcc864e0f33fda4e06fa81c3afe51884d942848e8885ec8f7`。
- 变更范围静态检查：应用无error/warning，有6项既有风格info；核心有2个既有unused import warning和1个既有命名info，未顺手清理无关代码。
- `git diff --check` 通过。

## 实际直播采样，不等同于真机流畅性验收

使用Windows libmpv无画面输出，每平台30秒、两轮；没有旧版同条件实测，不据此宣称起播速度提升百分比。
firstProgress是open后首次播放时钟前进，不是可见首帧，也不包含前置API请求时间；JSON另存requestMs。

| 平台 | 两轮firstProgress（毫秒） | 两轮SDK重新缓冲/播放器错误 |
| --- | --- | --- |
| B站 | 2467 / 587 | 均0 / 0 |
| 斗鱼 | 1096 / 1179 | 均0 / 0 |
| 抖音 | 1117 / 420 | 均0 / 0 |
| 虎牙 | 未出流 / 未出流 | 每轮0 / 1，不能计为流畅通过 |

虎牙额外复查：房间660000，备用线路 `tx.flv.huya.com` 30秒未出流；首次独立HTTP检查首CDN `al-game.flv.huya.com` 的HTTP和HTTPS均返回403。
重新获取地址再次检查时，首CDN的HTTP/HTTPS均返回200及FLV文件头，备用CDN仍返回403；存在波动，不能把第一次失败简单归结为永久封禁或确定的代码缺陷。
尚未确定鉴权、CDN还是环境原因；本轮没有修改虎牙签名算法，不能据此宣称虎牙已修好。
随后再次运行首线路30秒libmpv探针仍为no-progress；HTTP能读取文件头并不等于播放器能够持续播放，结果另存 `huya-recheck-line0.json`。
探针直开指定线路，不包含产品控制器的自动恢复/切线流程。

采样RSS约384–423MiB，仅短采样，不代表已证明不存在内存泄漏。
原始结果：`E:/2/dart_simple_live-master/simple_live_app/build/performance-20261107/native-live-samples.json`、`huya-alternate-line.json`及同目录日志。
当前ADB设备列表为空；手机真机、可见视频帧率、2小时以上稳定性及真实全屏/前后台切换未执行。

## 每次发版固定复查

以下命令在PowerShell运行；不清理build，不覆盖已有采样文件。

```powershell
Set-Location E:/2/dart_simple_live-master/simple_live_app
$env:PUB_CACHE='E:/2/dart_simple_live-master/simple_live_app/build/pub-cache'
& C:/Temp/simple_live_flutter_sdk/bin/flutter.bat test --no-pub --reporter expanded --timeout 30s
if ($LASTEXITCODE -ne 0) { throw 'Application regression failed' }

Set-Location E:/2/dart_simple_live-master/simple_live_core
$tests = @(Get-ChildItem test -Filter '*_test.dart' | Where-Object Name -ne 'simple_live_core_test.dart' | ForEach-Object FullName)
& C:/Temp/simple_live_flutter_sdk/bin/cache/dart-sdk/bin/dart.exe test @tests --reporter expanded
if ($LASTEXITCODE -ne 0) { throw 'Core offline regression failed' }
```

四平台各30分钟无画面长时采样（本命令未执行）：

```powershell
Set-Location E:/2/dart_simple_live-master
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
& C:/Temp/simple_live_flutter_sdk/bin/cache/dart-sdk/bin/dart.exe --packages=simple_live_app/.dart_tool/package_config.json tools/performance/native_live_probe.dart --libmpv=E:/2/dart_simple_live-master/simple_live_app/build/windows/x64/runner/Release/libmpv-2.dll --seconds=1800 --rounds=1 "--output=E:/2/dart_simple_live-master/simple_live_app/build/performance-20261107/soak-$stamp.json"
if ($LASTEXITCODE -ne 0) { throw 'Inspect failed/no-progress platforms in JSON' }
```

固定验收：不得出现重复订阅、关闭后更新或open次数增加；容量上限测试必须通过。
实际流畅性须在同设备、同画质、同CDN和网络条件下对比旧版：记录前置请求、可见首帧、SDK缓冲次数和累计时长、卡帧、CPU/GPU/RSS，以及连续2小时和至少50次进出房间/全屏/前后台的趋势。
若上游下播或鉴权失败，将其标为取流错误，不计为性能通过；没有可见画面采样时不报告FPS。

## 交付文件

目录：`E:/2/dart_simple_live-master/simple_live_app/build/performance-20261107`。

- `SimpleLive-2.0.12-windows-x64-setup.exe`
- `SimpleLive-2.0.12-android-arm64-v8a.apk`（常见手机）
- `SimpleLive-2.0.12-android-armeabi-v7a.apk`
- `SimpleLive-2.0.12-android-x86_64.apk`
- `SHA256SUMS.txt`

已校验包版本与Android签名；未在用户设备上执行安装器或覆盖安装，不把编译成功等同于安装/使用已验收。
