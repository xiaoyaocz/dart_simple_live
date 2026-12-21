## Release

本仓库提供 `Release` 安装包与压缩包，见 [GitHub Releases](https://github.com/June6699/dart_simple_live/releases) 页面。

当前提供下面这些平台：

- Android `apk`
- Android TV 拆分 `apk`
- Windows `zip`
- Windows `exe`
- Linux `zip`
- Linux `deb`
- Mac `dmg`
- iOS `ipa`

## 特别说明

桌面用户可前往 [simple_live_desktop](https://github.com/xiaoyaocz/simple_live_desktop) 体验原作者 [xiaoyaocz](https://github.com/xiaoyaocz) 使用`Rust`重写的客户端，高性能、低内存占用，支持Windows、Linux、Mac。

> [!IMPORTANT]
>
> 从 Flutter 版迁移关注或观看记录到 Rust 版时，可使用 [配置转换工具](https://show.june6699.top/convert)。转换在浏览器本地完成，不会上传账号 Cookie 或完整配置包。该工具源码见 [simple-live-rust-converter](https://github.com/June6699/simple-live-rust-converter)。
>

<p align="center">
    <img width="128" src="/assets/logo.png" alt="Simple Live logo">
</p>
<h2 align="center">Simple Live</h2>

<p align="center">
简简单单的看直播
</p>

![浅色模式](/assets/screenshot_light.jpg)

![深色模式](/assets/screenshot_dark.jpg)

## 仓库说明

- fork 来源：[原作者仓库 xiaoyaocz/dart_simple_live](https://github.com/xiaoyaocz/dart_simple_live)
- 当前公开仓库：`June6699/dart_simple_live`
- 想自己开发功能、提交 PR：[CONTRIBUTING.md](/CONTRIBUTING.md)，从环境搭建到 AI 协作的完整流程都在里面

## 支持项目

Simple Live 会继续保持开源和免费使用。赞助费用主要用于同步服务、域名和构建测试等维护开销。

更多社区反馈与赞助鸣谢见 [THANKS.md](/THANKS.md)。

<p align="center">
  <img width="360" src="/assets/support_wechat.png" alt="微信收款码">
</p>


## 用户群

### QQ群+微信小号

<table width="100%">
  <tr>
    <!-- 左列：QQ群，占50%宽度，图片居中 -->
    <td width="40%" style="text-align: center; vertical-align: middle; padding: 0 10px;">
      <img 
        src="./images/README/image-20261020234152162.png" 
        height="600" 
        alt="SimpleLive用户群"
      >
    </td>
    <!-- 右列：微信，占50%宽度，图片居中 -->
    <td width="50%" style="text-align: center; vertical-align: middle; padding: 0 10px;">
      <img 
        src="./images/README/image-20261020234208921.png" 
        height="600" 
        alt="微信小号"
      >
    </td>
  </tr>
</table>
## 远程同步服务

当前远程同步使用临时房间服务，默认直连自建服务器，并保留 Cloudflare Worker 作为备用：

- 默认服务状态页：`https://june6699.top/health`
- 默认 WebSocket 地址：`wss://june6699.top/sync`
  - 2026-09-25 起迁移至 june6699.top 并更换正式 TLS 证书；旧地址 sync.furry.mo.cn 已退役
- Cloudflare 备用地址：`wss://simple-live-sync.3439394104.workers.dev/sync`

普通用户不需要自己配置服务器；创建房间、扫码或输入房间号即可同步。自建服务器和 Cloudflare Worker 是两个独立后端，房间状态不共享，两台设备必须选择同一个同步服务。浏览器直接打开 `/sync` 显示 `websocket upgrade required` 是正常的，因为 `/sync` 只给 App 的 WebSocket 使用。

已知限制：

- 房间 600 秒后自动过期。
- 创建者退出或断开后，房间会销毁。
- 单房间最多 8 个连接。
- 单条同步消息最大 1 MB。
- 服务只做临时转发，不保存关注、历史、Cookie、屏蔽词等内容。
- 账号 Cookie 等同于登录态：发送前会提示风险，接收端必须在本机确认后才会写入，不会静默覆盖当前账号。
- 这不是账号云同步；不会跨天、跨设备持续自动同步。
- 如果默认服务暂时不可用，可在设置里切换到 Cloudflare Worker 备用服务、自定义服务、局域网同步或 WebDAV。使用 Cloudflare Worker 时，部分网络环境仍可能需要代理。

可配置项：

- 主 App 和 TV App：同步服务可选择“自建服务器（默认）”“Cloudflare Worker（备用）”或“自定义地址”。打开选择窗口后会自动执行 WebSocket ping/pong 检测，并在每项右侧显示延迟或不可用状态。
- 未设置同步代理时，三个同步服务都直接连接；填写本地代理端口后，自建、Cloudflare 和自定义服务都会统一使用该端口。Cloudflare 备用服务在部分网络下可能需要代理。
- 主 App：在 `数据同步 -> 连接方式` 中填写本地代理端口；留空为直连，填写 `1-65535` 的数字（例如 `51888`）后使用本机 `127.0.0.1:<端口>`。用户不需要填写 `127.0.0.1`、完整 URL 或 `direct`；旧版地址会兼容迁移。
- 代理端口不是固定值，请在自己的代理软件里查看本机 HTTP 代理端口。比如 v2rayN、Clash、Mihomo 等软件一般会在设置或端口页面显示 `HTTP Port` / `Mixed Port`。

## 配置导入

新版配置包会导出设置、关注、标签、历史、弹幕屏蔽词和屏蔽词预设；Cookie、WebDAV 密码等敏感内容默认不会写入配置包。需要迁移登录态时，可在导出弹窗中显式选择包含 Cookie，并只把文件发送给自己的可信设备；导入时也需要确认是否恢复 Cookie。

兼容说明：

- 支持导入新版 `simple_live_profile.json`。
- 支持导入旧版 `simple_live_config.json`，但旧版“其他设置导出”本身通常只包含设置和弹幕屏蔽词，不一定包含关注列表。
- 支持兼容旧 WebDAV/同步备份里的关注、标签、历史数组格式。
- 如果旧备份文件仍然提示格式错误，或关注列表没有恢复，可以提交备份文件样例和报错信息用于补充兼容。

## 关注报告分享站

关注列表可以导出后在独立分享站生成网页报告：[https://show.june6699.top](https://show.june6699.top)。

分享站会统计关注数量、标签数、特别关注数和平台分布，也提供标签云、关注时间趋势以及按平台、标签和关键词筛选主播的列表。它只读取关注与标签数据，不要求登录，也不会保存 Cookie、账号 Token、弹幕设置或观看历史。

生成的报告链接默认公开，拿到链接的人可以查看对应快照；报告删除令牌只在创建时返回，并保存在创建者当前浏览器中。分享前请确认主播昵称、标签和关注时间可以公开。

TV 版已在 `Android Emulator - Medium_Phone`（`Android 16 / API 36 / x86_64`）完成基础验证，虎牙、斗鱼、抖音直播可正常播放。TV 播放建议保持 `硬件解码` 开启。

TV 下载建议：

- `SimpleLive-TV-arm64-v8a-release.apk`：适合大多数 64 位安卓电视 / 电视盒子，`NVIDIA SHIELD Android TV` 优先下载这个。
- `SimpleLive-TV-armeabi-v7a-release.apk`：适合较老的 32 位安卓电视设备。
- `SimpleLive-TV-x86_64-release.apk`：适合 Android Studio / AVD 模拟器等 `x86_64` 环境。
- 如果不确定设备架构，优先看系统信息里的 `arm64-v8a / armeabi-v7a / x86_64`，不要盲下“最新版”。
- 盒子能不能装、哪些老型号因系统版本过低无法安装：[电视盒子兼容性清单.md](电视盒子兼容性清单.md)

## 实时字幕

当前版本暂时下线实时字幕入口，相关开关、样式和模型说明不再对外展示。

原因是目前本地可用的语音识别模型效果还不够好，对直播场景里的口音、背景音乐、多人连麦和嘈杂环境泛化能力不足，识别质量与稳定性还不达标；底层能力暂时保留，后续模型效果满足可用标准后再恢复入口。

## 抖音/快手/斗鱼配置 Cookie

[Simple Live 抖音/快手/斗鱼 Cookie 获取和导入教程 | June's Blog](https://june6699.github.io/posts/simple-live-抖音-cookie-获取和导入教程/)

抖音播放可以使用内置 `ttwid` 兜底，但房间名 / 主播名搜索经常要求登录态。搜索不可用时，需要在 `账号管理 -> 抖音 -> Cookie登录` 粘贴桌面浏览器登录后的完整 Cookie，不要只粘贴单个 `ttwid`。

电脑端获取方式：

- 在浏览器打开 `www.douyin.com` 或 `live.douyin.com` 并登录。
- 按 `F12` 打开开发者工具，切到 `Network / 网络`。
- 刷新页面或随便点一次页面，让浏览器产生一个抖音域名请求。
- 点开任意 `douyin.com` 请求，在 `Request Headers / 请求标头` 找到 `cookie`。
- 复制 `cookie` 后面完整的一大串，粘贴到 SimpleLive 的抖音 Cookie 登录框。

应用也兼容直接粘贴 `Cookie: xxx`，或粘贴浏览器复制出来的整段请求头；会自动从其中提取 `cookie` 字段。Android / iOS 端只保留粘贴 Cookie 和文件导入，搜索 Cookie 建议仍从电脑浏览器获取后粘贴或同步。TV 端不内置浏览器，请从主 App 同步完整 Cookie。

抖音账号页会尝试从完整 Cookie 的 `sid_guard` 中解析预计剩余有效期；如果只配置了 `ttwid`，或请求头 Cookie 里没有可解析的过期信息，会提示有效期无法判断。Cookie 仍可能因退出登录、改密或平台风控提前失效。

## 支持直播平台

- 虎牙直播
- 斗鱼直播
- 哔哩哔哩直播
- 抖音直播
- 快手直播

## IPTV 公开直播源说明
本项目 IPTV 功能所有直播源均来自公开开源项目，完整保留作者原始内容、公告频道、赞助提示，不做任何过滤或删除，尊重所有原作者的权益与劳动。

### 源列表与作者信息
| 源名称 | 作者 | 项目地址 | 开源协议 | 说明 |
| --- | --- | --- | --- | --- |
| suxuang全量源 | suxuang | [suxuang/myIPTV](https://github.com/suxuang/myIPTV) | 项目开源 | 全量多节点源，频道覆盖全面，每日自动更新 |
| vbskycn 全量源 | vbskycn | [vbskycn/iptv](https://github.com/vbskycn/iptv) | 项目开源 | 427 个频道，覆盖完整央视、卫视与地方省份台，每 6 小时自动更新 |
| zhi35聚合源 | zhi35 | [zhi35/iptv](https://github.com/zhi35/iptv) | 项目开源 | 每日 3 更，含港澳台与直播中国慢直播，IPv4+IPv6 |
| fanmingming咪咕源 | fanmingming | [fanmingming/live](https://github.com/fanmingming/live) | GPL-3.0 | 最知名公开源，咪咕/央视频 CDN 189 频道，每日多更 |
| fanmingmingIPv6源 | fanmingming | [fanmingming/live](https://github.com/fanmingming/live) | GPL-3.0 | 经典 IPv6 列表，需终端支持 IPv6 网络 |
| hujingguang实时源 | hujingguang | [hujingguang/ChinaIPTV](https://github.com/hujingguang/ChinaIPTV) | 项目开源 | 405 频道央视+省市台，小时级近实时更新 |
| hacks.tools日更源 | hacks.tools | [iptv.hacks.tools](https://iptv.hacks.tools/) | 项目开源 | 每日多次更新，卫视/地方/电影/儿童丰富 |
| xisohi全量源 | xisohi | [xisohi/CHINA-IPTV](https://github.com/xisohi/CHINA-IPTV) | 项目开源 | TXT 格式 1200+ 条，含教育台与台港澳 |
| iptv-org国际源 | iptv-org | [iptv-org/iptv](https://github.com/iptv-org/iptv) | Unlicense | 全球 11000+ 频道，国际频道为主 |
| DataShare海外源 | DataShare-duo | [DataShare-duo/IPTV-Source](https://github.com/DataShare-duo/IPTV-Source) | 项目开源 | 海外节点直连，CDN加速，适配境外网络，央视频道完整 |
| peterh 镜像源 | peterhchina | [peterhchina.github.io/iptv/](https://peterhchina.github.io/iptv/) | 项目开源 | 全量源同步镜像，每日自动更新 |

全部源地址的详细实测数据（频道数、协议分布、镜像链、专项列表）见仓库根目录 `IPTV_SOURCES.md`。刷新时可选仅更新部分源，不喜欢的源可停用或删除。

### 作者重要提示
根据 vbskycn 源官方说明：
> 不观看节目的时候建议退出软件，保持后台运行会让设备持续全速运行，浪费电力、占用网络带宽，同时消耗源服务器带宽，加速设备老化。如果服务器检测到设备异常浪费大量带宽，可能会自动封禁对应 IP 地址。

### 分流与容灾逻辑
- 首次启动会从前 3 个全量源中随机选择一个作为默认，避免所有用户集中访问同一服务器，自动分摊流量压力。
- 每个源配置多个镜像地址，单地址 5 秒连接超时后自动切换，所有源全部无法访问才会报错，用户无需手动操作。
- 所有源内的作者公告、赞助宣传频道均完整保留，不会被自动过滤。

## APP 支持平台

- [x] Android
- [x] iOS
- [x] Windows
- [x] MacOS
- [x] Linux
- [x] Android TV
- [x] TV-windows（TV的UI在Windows上运行，相较纯TV，此版本支持多开）

## 环境

- Windows / Android / Android TV 本地 Flutter：`3.41.9`
- Linux 本地 WSL Flutter：`3.38.10`

## 参考及引用

[AllLive](https://github.com/xiaoyaocz/AllLive) `本项目的 C# 版，有兴趣可以看看`

[xiaoyaocz/dart_simple_live](https://github.com/xiaoyaocz/dart_simple_live) `当前公开仓库的上游 fork 来源`

[dart_tars_protocol](https://github.com/xiaoyaocz/dart_tars_protocol.git)

[wbt5/real-url](https://github.com/wbt5/real-url)

[lovelyyoshino/Bilibili-Live-API](https://github.com/lovelyyoshino/Bilibili-Live-API/blob/master/API.WebSocket.md)

[IsoaSFlus/danmaku](https://github.com/IsoaSFlus/danmaku)

[BacooTang/huya-danmu](https://github.com/BacooTang/huya-danmu)

[TarsCloud/Tars](https://github.com/TarsCloud/Tars)

[YunzhiYike/douyin-live](https://github.com/YunzhiYike/douyin-live)

[5ime/Tiktok_Signature](https://github.com/5ime/Tiktok_Signature)

[EmojiAll 抖音平台表情](https://www.emojiall.com/zh-hans/platform-douyin) `感谢提供抖音平台表情参考，项目内仅作为本地静态表情资源使用`

[SlotSun/dart_simple_live](https://github.com/SlotSun/dart_simple_live) `斗鱼 safeAuth Cookie 续期与 expire=0 断流缓解方案参考（其 v1.8.13，issue #182 / #177）`

[fancerest-png/dart_simple_live](https://github.com/fancerest-png/dart_simple_live) `斗鱼扫码登录流程参考（PR #190 feat-douyu-qr-login 分支，经其文档核对）`

## 声明

本项目的功能基于互联网上公开资料整理与开发，无任何破解、逆向工程等行为。

本项目仅用于学习交流编程技术，严禁用于商业目的。如有任何商业行为，均与本项目无关。

如果本项目存在侵犯您合法权益的情况，请及时联系开发者，开发者会及时处理相关内容。

## 绝对禁止更新的一些功能

> [!WARNING]
>
> 不碰账号，不碰钱，不碰写操作，不碰官方活动。

- 官方账号登录、注册、找回密码、实名、绑定手机、未成年人模式。
- 官方账号维度的关注、取关、拉黑、消息已读、历史同步、收藏同步。
- 任何充值相关功能：钱包、余额、B币、银瓜子、金瓜子、虎牙币、电池、礼物背包、订单、退款、兑换码、优惠券。
- 任何付费互动：送礼物、上头条、上舰、续费大航海、开贵族、点亮粉丝牌、付费表情、充电、打赏。
- 任何“发出去”的直播互动：发送弹幕、评论、点赞、分享任务、投票、PK 助力、上麦申请、连麦申请。
- 任何社交功能：点赞、私信、群聊、应援团消息、用户聊天、主播私信。
- 任何治理功能：举报、申诉、房管、禁言、踢人、拉黑官方账号关系。
- 任何官方活动：抽奖、福袋、红包、竞猜、宝箱、签到、任务中心、经验成长、勋章升级、直播间成就。
- 任何主播后台：开播、改标题、改分区、公告、商品橱窗、收益、数据后台、粉丝管理。
- 任何电商闭环：直播间购物、商品跳转下单、会员购、店铺、带货组件。
- 离线缓存、录播下载、源流下载、批量导出。
- 完整首页推荐流、热榜、官方消息中心、Push 通知中心。
- 动态发布、评论发布、社区互动、投稿。
- 官方账号体系下的“我的”页面复刻，比如钱包、勋章、等级、任务、资产全量展示。
- 过于完整的录播 / 回放 / 追更体系，尤其是能替代用户回到官方 App 的那种。



## Star History

<a href="https://www.star-history.com/?repos=june6699%2Fdart_simple_live&type=date&legend=top-left">

 <picture>
   <source media="(prefers-color-scheme: dark)" srcset="https://api.star-history.com/chart?repos=june6699/dart_simple_live&type=date&theme=dark&legend=top-left" />
   <source media="(prefers-color-scheme: light)" srcset="https://api.star-history.com/chart?repos=june6699/dart_simple_live&type=date&legend=top-left" />
   <img alt="Star History Chart" src="https://api.star-history.com/chart?repos=june6699/dart_simple_live&type=date&legend=top-left" />
 </picture>
</a>

