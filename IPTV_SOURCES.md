# Simple Live IPTV 源收集与使用说明

本文档收录 Simple Live 预置与推荐使用的公开 IPTV 直播源，全部经本机直连实测（不走代理），附来源链接、更新频率、覆盖范围与软件内使用方法。数据实测时间 2026-12-22（上一版为 2026-11-21）。

本轮复测口径：大陆家用宽带直连、不挂代理；对每个源抽取 央视 CCTV1–17 / CCTV5+ / CGTN 与 32 个省级卫视（共 51 个目标频道）的线路，先做 HTTP 探测（沿用旧版软件探活逻辑：只发 `GET + Range: bytes=0-1023`，拿到任意 HTTP 响应就算绿/黄），再拉取 m3u8 子清单与首个分片确认是否真能播；部分代表频道另用 ffprobe 校验视频编码与分辨率。每个频道最多取前 4 条线路抽样，抽样条数见各表。

复测后软件代码已同步改造：`lib/services/iptv_line_probe.dart` 改为校验 HTTP 2xx、内容类型与 m3u8 子清单/首个分片后才记绿/黄，403/404/400/500、200 返回 HTML/纯文字、分片拉不动一律记红。下文表格里的「软件绿/黄」「假绿」均按旧版口径统计，方便对照旧问题。


## 一、在用源（当前预置 7 个）

### 1.1 本轮新增推荐源

| 名称 | 仓库 | 更新频率 | 频道规模 | 抽测可播 | 目标频道覆盖 | 定位 |
|------|------|----------|----------|----------|--------------|------|
| bestfan全量源 | best-fan/iptv-sources | 每日（Jenkins 约 04:40 构建） | 367 条 / 74 频道 | 175/182（96%） | 48/51 | 主力 |
| TVBox_live精选源 | Supprise0901/TVBox_live（live.txt） | 每日测速筛选 | 785 条 / 248 频道 | 198/202（98%） | 51/51 | 主力，唯一满覆盖 |
| YueChan GNTV源 | YueChan/Live（GNTV.m3u） | 每日多次 | 160 条 / 158 频道 | 46/48（96%） | 42/51 | 国际/港台/湖南北京补充 |
| zilong地方源 | zilong7728/Collect-IPTV（best_sorted.m3u） | 每日 | 556 条 / 556 频道 | 18/30（60%） | 17/51 | 地方台补充 |

- bestfan全量源：央视 18/18 全通（CCTV1–17 与 CCTV5+ 均有可用线路），卫视 30/32（缺 湖南卫视、北京卫视）；ffprobe 复核 CCTV1、CCTV5、东方卫视、浙江卫视为 h264 1920x1080。缺 湖南卫视、北京卫视、CGTN（湖南线路本机连接超时）。GitHub raw 直连约 0.5 秒，作者镜像 `gh.bravetimes.cn` 约 1.2 秒可用。仓库 1211 stars，MIT 协议。
- TVBox_live精选源：CCTV1–17、CCTV5+、CGTN 与 32 个省级卫视全部有可播线路（51/51，本轮唯一满覆盖），抽测 202 条 198 条通过子清单+分片校验；ffprobe 复核 CCTV1、CCTV5、湖南、浙江、东方均能出视频流（部分线路为 720x576 或 HEVC）。列表每天做测速筛选，主体线路不带签名，另有 37 条带时效签名 URL，过期后由软件自动换线。
- YueChan GNTV源：分组为国际频道 70、央视卫视 53、地方频道 21、港台频道 16；补上了 bestfan 缺的 湖南卫视、北京卫视，以及大量国际/港台频道；缺 江苏卫视、湖北卫视等 9 个省台。ffprobe 复核 CCTV1、CCTV5、浙江、东方、湖南均为 h264 1920x1080。仓库 1608 stars。注意同仓库的 IPTV.m3u 是 96 条 rtp:// 组播地址，家宽播不了，别选错文件。
- zilong地方源：其他频道 189、浙江 64、湖南 54、卫视 30、吉林 23、港澳台 22、央视 19，地方台最丰富；央视/卫视条数少、可用率一般，只适合当地方台补充，不要当主力。仓库 2936 stars，每日 12 时左右更新（文件头 `Generated-Time`）。

### 1.2 保留的原有源

| 源 | 抽测条数 | 实际可播 | 目标频道覆盖 | 结论 |
|----|----------|----------|--------------|------|
| xisohi全量源 | 196 | 94（47%） | 48/51 | 央视频道完整、可用线路仍多；83 条假绿里多数是 IPv6 线路 400 与分片断流；保留 |
| DataShare海外源 | 199 | 128（64%） | 46/51 | 可用率稳定，央视与卫视均衡；保留 |
| vbskycn全量源 | 23 | 13（57%） | 9/51 | 地方/电影/纪录丰富，央视只剩 CCTV3/8/12/13/CGTN 等 6 条；保留作补充 |

### 1.3 预置源去留

- 在用 7 个：bestfan全量源、TVBox_live精选源、xisohi全量源、DataShare海外源、YueChan GNTV源、zilong地方源、vbskycn全量源
- 已下架 8 个旧预置：suxuang、zhi35、fanmingming咪咕、fanmingmingIPv6、hujingguang、hacks.tools、peterh、iptv-org；另有若干考察未收录的仓库，统一移到文末附录作备用记录
- 每个在用源都配了 `gh.bravetimes.cn` 镜像作第二地址：主地址 5 秒超时后自动切换，避免 GitHub raw 偶发 15–36 秒慢响应导致整源拉取失败

> [!NOTE]
> 以上调整已写入代码：`simple_live_app/lib/services/iptv_service.dart` 与 `simple_live_tv_app/lib/services/iptv_service.dart` 的 `defaultPresetSourcePool` 现均为上述 7 个源；靠 `IptvPresetVersion` 版本号迁移，升级后自动启用新增预置源并清空旧聚合缓存与旧探活状态，不需要用户手动重配。探活逻辑同步改为真实可播性校验（见第二节），移动端/桌面端与 TV 端同步生效。改动尚未重新编译，等下次构建生效。


## 二、为什么显示绿色却播不了

先看旧版软件里绿色是怎么判定的（移动端/桌面端与 TV 端的 iptv_channels_controller.dart / iptv_player_controller.dart 逻辑一致）：

- 频道页探活用 Dio 对线路地址发 `GET + Range: bytes=0-1023`，连接/读取超时各 5 秒。只要拿到 HTTP 响应且耗时小于 2 秒就记绿色（1），2 秒以上记黄色（2）；请求抛错时，只要带 HTTP 状态码（如 403、404、400、500）也按耗时记绿/黄；只有连接超时、DNS 失败、SSL 错误这类拿不到响应的才标红（3）。
- 也就是说，绿色只代表「服务器很快回了一个 HTTP 响应」，不代表「这里有视频流」。

本轮对在用的 7 个源共测算 880 条目标频道线路：按旧版软件规则会亮绿/黄的 770 条，实际验证能播的 672 条，98 条（12%）是「绿着但播不了」。原因分五类：

1. HTTP 错误码被当成可用：403 共 34 条、400 共 18 条、404 共 6 条。xisohi 的移动 IPv6 网关线路大量返回 400 或 403——在旧版里全是绿灯，点开就转圈。
2. 200 但返回的不是视频：共 7 条，返回 HTML 错误页或纯文字（如 yuechan_gn 里 migu.php 返回 200 文本「此ID违规…」），旧探活只看状态码，不检查内容。
3. 主清单能拉、分片拉不动：共 33 条，m3u8 主清单 200，但子清单或首个 ts 分片 403、404、断连（xisohi 为主）。旧探活只读前 1KB，不解析 m3u8。
4. 状态缓存与暖启动：绿/黄缓存 30 分钟、红 10 分钟；「最近已知状态」跨会话落盘，进频道页先按上次状态点亮再排队重探；单轮最多探 500 条，超出上限的线路沿用旧状态。上一回是绿的，这半小时挂了仍显示绿。
5. 探活和播放器环境不同：探活是本机 Dio，播放是 media_kit（mpv）。设备不支持 HEVC、服务器校验 UA/Referer、HTTPS 证书、电视盒子没有 IPv6、线路限并发等，都会让绿灯线路起播失败；此时播放器会在缓冲 8 秒后重载一次、再缓冲则自动换线。另外手机测出的绿灯，不代表电视盒子也能播。

旧预置源把假绿问题放大了：已下架的 fanmingming咪咕源 84 条全部 403、zhi35 与 fanmingmingIPv6 大量 400、suxuang 多条 404/500、hujingguang 分片断流，旧版下靠它们合计多出约 308 条假绿；连同全部候选源一起测时（24 个源 2047 条）假绿是 406 条。明细见附录。

本次改造后（移动端/桌面端与 TV 端同步，`lib/services/iptv_line_probe.dart`）：探活只认 HTTP 200/206；403/404/400/500 直接判红；200 但内容既不是 `#EXTM3U` 也不是 TS/FLV/MP4 字节流（HTML 错误页、纯文字）判红；m3u8 会递归拉子清单和首个分片，子清单或分片拉不动也判红。只有真正拿到可播流才记绿（2 秒内）或黄（超过 2 秒）。预置源池升级时同时清空旧版口径留下的「最近已知状态」缓存，避免旧绿灯残留。

配套的几处体验修复：探活改为 16 并发 worker 池逐条领取、单条总预算 10 秒，慢线路不再拖住整批；关闭「进页自动刷新」时，增删/启停源后也会按新源集合重拉，不再返回旧缓存；播放页换线后 500ms 宽限期内丢弃旧线路迟到的错误事件，缓冲超时定时器绑定发起时的线路，避免误切刚切好的线路。

实操建议：看到绿灯先别急，点开让播放器自动换线；线路选择列表里手动挑别的源；想重新确认就进播放页触发强制复探，或直接停用那一类明显失效的源。


## 三、源总览

| 名称 | 作者 | 更新频率 | 频道规模 | 覆盖 | 本轮可播抽样 | 定位 |
|------|------|----------|----------|------|--------------|------|
| TVBox_live精选源 | Supprise0901 | 每日测速 | 785 条 / 248 频道 | 央视/卫视/地方/其他 | 198/202（98%） | 主力 |
| bestfan全量源 | best-fan | 每日 | 367 条 / 74 频道 | 央视/卫视 | 175/182（96%） | 主力 |
| xisohi全量源 | xisohi | 约每周 | 1214 条 / 850 频道 | 央视/卫视/地方/教育/台港澳 | 94/196（47%） | 保留 |
| DataShare海外源 | DataShare-duo | 不定期（文件头日期每日） | 479 条 / 70 频道 | 央视/卫视/教育/少儿 | 128/199（64%） | 保留 |
| YueChan GNTV源 | YueChan | 每日多次 | 160 条 / 158 频道 | 国际/央视卫视/地方/港台 | 46/48（96%） | 补充 |
| zilong地方源 | zilong7728 | 每日 | 556 条 / 556 频道 | 地方台为主 / 港澳台 | 18/30（60%） | 可选补充 |
| vbskycn全量源 | vbskycn | 每 6 小时 | 317 条 / 314 频道 | 地方/电影/纪录 | 13/23（57%） | 保留作补充 |


## 四、各源详情与地址

### 4.1 bestfan全量源（主力）

项目地址：[best-fan/iptv-sources](https://github.com/best-fan/iptv-sources)

- 主播放列表：`https://raw.githubusercontent.com/best-fan/iptv-sources/main/cn_all.m3u8`
- 作者镜像：`https://gh.bravetimes.cn/https://raw.githubusercontent.com/best-fan/iptv-sources/main/cn_all.m3u8`
- 分类列表：`cn_cctv.m3u8`（148 条 / 37 频道）、`cn_province.m3u8`（214 条 / 34 频道）、`cn_pay.m3u8`（付费频道）
- 带 `_status` 后缀的版本在每个频道名里附带分辨率与流畅度标注（如 `CCTV-1 (1080p)`），软件解析频道名后可能影响同名合并，优先用不带 `_status` 的版本
- 标准 M3U 文本（后缀写 m3u8，内容为 `#EXTM3U`），文件头 `#DATE: 2026-12-22 04:44:27`，Jenkins 每日约 04:40 自动构建；GitHub raw 约 0.5 秒，作者镜像约 1.2 秒
- 实测：367 条 / 74 频道；主体分组 央视频道 135 条、卫视频道 213 条；抽测 182 条中 175 条通过子清单+分片验证（96%）；CCTV1–17、CCTV5+ 全有可用线路，卫视 30/32；ffprobe 复核 CCTV1、CCTV5、东方、浙江均为 h264 1920x1080
- 缺口：湖南卫视（线路 124.228.160.215:9901 连接超时）、北京卫视、CGTN；首条 `CCTV-1 (720p)`（group=General）指向海外 IP 74.91.26.218，实测失败
- 协议：367 条线路中 http 333 条、https 34 条，全部为直连直播流，无 rtp 组播


### 4.2 TVBox_live精选源（主力）

项目地址：[Supprise0901/TVBox_live](https://github.com/Supprise0901/TVBox_live)

- 播放列表：`https://raw.githubusercontent.com/Supprise0901/TVBox_live/main/live.txt`（TXT `#genre#` 格式）
- 镜像：`https://gh.bravetimes.cn/https://raw.githubusercontent.com/Supprise0901/TVBox_live/main/live.txt`
- 实测 785 条 / 248 频道，列表经过每日测速筛选，主体线路为直连 http/https 单播；另含 37 条带时效签名的 URL，过期后软件会自动换线
- 抽测 202 条中 198 条通过子清单+分片校验（98%），CCTV1–17、CCTV5+、CGTN 与 32 个省级卫视全部有可播线路（51/51，本轮唯一满覆盖）
- ffprobe 复核 CCTV1、CCTV5、湖南、浙江、东方均能出视频流，部分线路为 720x576 或 HEVC（设备不支持 HEVC 时播放器会自动换线）
- 注意：raw 直连偶发超时（本轮测过一次 15 秒），代码里已配镜像兜底


### 4.3 xisohi全量源（保留）

项目地址：[xisohi/CHINA-IPTV](https://github.com/xisohi/CHINA-IPTV)

- 播放列表：`https://raw.githubusercontent.com/xisohi/CHINA-IPTV/main/TV/live.txt`
- 镜像：`https://gh.bravetimes.cn/https://raw.githubusercontent.com/xisohi/CHINA-IPTV/main/TV/live.txt`
- TXT `#genre#` 格式，实测 1214 条 / 850 频道，分组：其他 809、卫视 201、央视 146、地方 50、教育 4、台港澳 4
- 本轮实测：抽测 196 条 94 条可播（47%），覆盖 48/51 目标频道（缺 陕西、新疆、青海卫视）；83 条假绿主要是移动 IPv6 网关线路返回 400/403，以及主清单可拉但分片断流
- 仓库另有 31 省单播目录（`Unicast/<省份>/`）与运营商组播目录（`Multicast/`），配套站点 [chinaiptv.pages.dev](https://chinaiptv.pages.dev)
- 结论：央视/卫视线数最足的源之一，保留


### 4.4 DataShare海外源（保留）

项目地址：[DataShare-duo/IPTV-Source](https://github.com/DataShare-duo/IPTV-Source)

- 播放列表：`https://raw.githubusercontent.com/DataShare-duo/IPTV-Source/refs/heads/main/movie_live.txt`
- 镜像：`https://gh.bravetimes.cn/https://raw.githubusercontent.com/DataShare-duo/IPTV-Source/refs/heads/main/movie_live.txt`
- TXT 格式，实测 479 条 / 70 频道，分组：卫视频道 278、央视频道 163、教育 19、少儿 19；文件头 `# 自动生成于 20261222`
- 本轮实测：抽测 199 条 128 条可播（64%），覆盖 46/51 目标频道（缺 CCTV6/10/11、CGTN、四川卫视）；ffprobe 复核 CCTV5、浙江、湖南可播（CCTV1 一条海外 IP 线路 ffprobe 失败）
- 结论：稳定，保留


### 4.5 YueChan GNTV源（补充）

项目地址：[YueChan/Live](https://github.com/YueChan/Live)

- 播放列表：`https://raw.githubusercontent.com/YueChan/Live/main/GNTV.m3u`
- 镜像：`https://gh.bravetimes.cn/https://raw.githubusercontent.com/YueChan/Live/main/GNTV.m3u`
- 实测 160 条 / 158 频道，分组：国际频道 70、央视卫视 53、地方频道 21、港台频道 16
- 仓库 1608 stars，GNTV.m3u 提交频繁（2026-12-22 当天 4 次更新），raw 直连约 0.3 秒
- 实测：抽测 48 条全部有 HTTP 响应，46 条可播（96%）；覆盖 42/51 目标频道，含 湖南卫视、北京卫视、深圳卫视、广东卫视等；缺 江苏卫视、湖北卫视、吉林卫视、山西卫视、海南卫视、新疆卫视、宁夏卫视、青海卫视、西藏卫视；ffprobe 复核 CCTV1、CCTV5、浙江、东方、湖南均为 h264 1920x1080
- 小坑：个别地址返回 200 文本（如 migu.php「此ID违规」），个别线路带时效 token，过期后由软件自动换线
- 注意：同仓库 `IPTV.m3u` 是 96 条 `rtp://` 组播地址（家宽无法直接播放），不要选错；仓库另有 `CUTV.txt`、`Hunan.txt`、`XPTV.json` 等专项文件


### 4.6 zilong地方源（可选补充）

项目地址：[zilong7728/Collect-IPTV](https://github.com/zilong7728/Collect-IPTV)

- 播放列表：`https://raw.githubusercontent.com/zilong7728/Collect-IPTV/main/best_sorted.m3u`（同目录还有 `best_sorted.m3u8`，内容相同）
- 镜像：`https://gh.bravetimes.cn/https://raw.githubusercontent.com/zilong7728/Collect-IPTV/main/best_sorted.m3u`
- 文件头 `# Generated-Time: 2026-12-22 12:54:31 CST`，每日更新；仓库 2936 stars
- 实测 556 条 / 556 频道 / 36 分组：其他频道 189、浙江 64、湖南 54、卫视频道 30、吉林 23、港澳台 22、央视频道 19、河北 18、江苏 17、四川 14、广东 14、安徽 10
- 抽测 30 条 18 条可播（60%），覆盖 17/51 目标频道（CCTV3/8/12/13、浙江、江苏、广东、深圳、湖南、陕西等）；地方频道多、央视卫视少，适合当地方台补充


### 4.7 vbskycn全量源（保留作补充）

项目地址：[vbskycn/iptv](https://github.com/vbskycn/iptv)

- 播放列表：`https://raw.githubusercontent.com/vbskycn/iptv/refs/heads/master/tv/iptv4.m3u`
- 镜像：`https://gh.bravetimes.cn/https://raw.githubusercontent.com/vbskycn/iptv/refs/heads/master/tv/iptv4.m3u`、`https://peterhchina.github.io/iptv/IPTV-V4.m3u`
- 实测 317 条 / 314 频道 / 11 分组：地方 165、电影 66、卫视 21、纪录 19、春晚 17、央视 12、儿童 9…
- 抽测 23 条 13 条可播（57%），覆盖 9/51 目标频道；列表里已没有 CCTV1、CCTV5，央视频道只剩 CCTV3/8/12/13/CGTN 等 6 条
- 部分线路走 `live.264788.xyz` 时有 SSL 证书告警（证书是 static.tv.darwinchow.com）
- 结论：地方/电影/纪录/春晚频道丰富，留一份作补充；旧版里内容相同的 hacks.tools 与 peterh 镜像已下架


## 五、软件内使用方法

### 5.1 预置源

当前版本内置的 7 个预置源：bestfan全量源、TVBox_live精选源、xisohi全量源、DataShare海外源、YueChan GNTV源、zilong地方源、vbskycn全量源（移动端/桌面端与 TV 端的 `lib/services/iptv_service.dart` 中 `defaultPresetSourcePool` 一致，每个源带 `gh.bravetimes.cn` 镜像）。旧预置源（suxuang、zhi35、fanmingming 两条、hujingguang、hacks.tools、peterh、iptv-org）已从预置列表移除；老用户升级后通过 `IptvPresetVersion` 自动迁移：新增预置源自动启用、用户原有的启停选择保留、旧聚合缓存和旧探活状态清空。自定义源不受影响。

启动后自动聚合全部启用源的频道，跨源同名频道合并为多线路。管理入口：

- 手机/桌面端：我的 → 账号管理 → IPTV 直播源区域，可启停、删除、恢复默认
- TV 端：设置 → 播放 → IPTV直播源管理，支持启停、删除、添加自定义源

不喜欢的源直接停用或删除即可，停用的源不参与聚合，也不会被刷新请求访问。


### 5.2 导入自己的 M3U 源

网上搜到的任意 M3U/TXT 地址（如 `https://a.autom3u.com/playlist/country/cn.m3u`）按以下步骤导入：

1. 打开账号管理页（TV 端为设置 → IPTV直播源管理）
2. 点「添加自定义源」，填写名称与地址
3. 确定后软件自动校验：8 秒内拉取并解析，成功提示解析到的频道数；地址不可达或解析为空不会写入
4. 添加即参与聚合，回到 IPTV 频道页即可播放

支持 M3U（`#EXTINF`）与 TXT（`#genre#`）两种格式，相对地址自动按订阅源 URL 补全。


### 5.3 按来源浏览与探活

- 频道页顶部可切换「按分组 / 按来源」两个维度；按来源时选择某个源，只显示含该源线路的频道
- 每个频道下方按线路源显示探活胶囊：绿=「可播 · Nms」（校验能拉到视频流且 2 秒内）、黄=「可播（较慢） · Nms」（校验可播但超过 2 秒）、红=「不可用」（403/404/400/500、200 返回 HTML/纯文字、子清单或分片拉不动、连接失败）、灰点=未检测（超出单轮 500 条探测上限或检测中）。新口径下绿/黄基本等同于能起播，仍会受设备 HEVC 解码能力、UA/Referer 校验等播放器环境差异影响，详见第二节
- 摘要行显示「共 N 条线路 · 可用 M 条」；播放器内「线路选择」列表同样标注每条线路的可播状态与延迟毫秒数


### 5.4 更新与刷新

- 公开源均为日更级，软件内聚合缓存按自然日失效：当天首次进入频道页自动重拉，当天内不再重复请求
- 刷新时可选部分源：点刷新按钮弹出源选择框（记忆上次选择），未选中的源沿用上次拉取结果，不再发起请求；选择会持久化，每日自动刷新同样遵循该范围
- 手动刷新当天成功一次后按钮置灰（提示「今日已更新」），次日自动恢复；不做后台定时更新，重启软件即完成当天更新
- 起播自动寻优：记忆源线路探测为红时，起播自动改选探测连通最快的线路；播放失败或长时间缓冲自动换线的兜底链路保持不变


> [!WARNING]
> 频道可用性随时段波动明显，探活结果只是参考信息（绿/黄缓存 30 分钟、红 10 分钟）；某源整体失效时删除或停用该源即可，播放失败会自动换线下一条线路。


## 六、实测说明

- 全部地址于 2026-12-22 在大陆网络环境下直连（不经代理）实测，抽样口径见文首
- 在用的 7 个源共抽测 880 条目标频道线路：按旧版探活规则会亮绿/黄 770 条，真实可播 672 条，12% 的「绿/黄」是假阳性：HTTP 403（34）、400（18）、404（6）、主清单可拉但分片断流（33）、200 但非视频（7）
- 复测脚本、源注册表与本次数据快照放在 `tools/iptv/`，用法见 `tools/iptv/README.md`；重新跑一遍即可复现上表 7 个源的数字
- GitHub 镜像时效性强：2026-11-21 实测可用的 `ghfast.top` 与 `gh-proxy.com` 本轮均不可用（前者连接被拒、后者连接超时）；GitHub raw 直连可达但偶发慢/断连（本轮个别请求 15–36 秒或 RemoteDisconnected）；`gh.bravetimes.cn` 本轮对 7 个源均可用（1.0–2.8 秒）。软件内按「原始 → 镜像」顺序兜底
- 频道数、分组数为实测当天的快照，以各项目实时发布为准


## 附录：已下架与不推荐的源（仅备用记录）

以下源已不在预置池与工具注册表里，留作记录；不建议手动添加。

### A. 已下架的旧预置源

| 源 | 抽测 | 实际可播 | 目标频道覆盖 | 下架原因 |
|----|------|----------|--------------|----------|
| suxuang全量源 | 190 | 13（7%） | 9/51 | 央视高清、咪咕央视大量连接失败，另有 404/500 |
| zhi35聚合源 | 53 | 2（4%） | 1/51 | 央视/卫视基本是移动 IPv6 网关线路，query 为空返回 400 |
| fanmingming咪咕源 | 84 | 0 | 0/51 | 84/84 全部 HTTP 403（gslbserv.itv.cmvideo.cn 拒绝） |
| fanmingmingIPv6源 | 53 | 2（4%） | 1/51 | IPv6 网关大量返回 400 |
| hujingguang实时源 | 50 | 0 | 0/51 | 47 条连接失败、3 条分片断流，每频道仅 1 条线路 |
| hacks.tools日更源 | 23 | 13（57%） | 9/51 | 与 vbskycn 同一份列表，已去重 |
| peterh镜像源 | 28 | 17（60%） | 13/51 | vbskycn 系列镜像，已去重 |
| iptv-org国际源 | 未抽测 | — | — | 整表 2.6MB / 11597 频道，本轮拉取耗时 67 秒，远超 5 秒超时会被判失败；需要国际频道可手动添加 `https://iptv-org.github.io/iptv/countries/cn.m3u`（165 频道，约 1.4 秒）备用 |

### B. 考察过但未收录的仓库

| 仓库 | Stars | 考察结果 |
|------|-------|----------|
| qwerttvv/Beijing-IPTV | 约 600 | 北京联通/移动两份列表各 135 条，全部指向 192.168.123.1 的 rtp 组播代理，家宽 57/57 失败，仅北京运营商专网可用 |
| Free-TV/IPTV | 较大 | 中国列表 `playlist_china.m3u8` 仅 21 条，抽测 17 条只有 CCTV4 一条可播 |
| BurningC4/Chinese-IPTV | 1662 | 58 频道单线路，全部是移动 `ottrrs.hl.chinamobile.com`；本机 50/50 连接失败 |
| HerbertHe/iptv-sources（m3u.ibert.me） | 9116 | 多为 epg.pw / freetv.fun 中继；抽测可播率 0–6% |
| Kimentanm/aptv | 2968 | `m3u/iptv.m3u` 121 条中 58 条 HTTP 错误，仅 1 个目标频道可播 |
| akiralereal/iptv | 3522 | 仓库内 IPTV.m3u 仅 20 条地方/国际精选，无央视卫视 |
| ssili126/tv | 2078 | 14093 条几乎全是运营商组播代理（rtp），需同运营商网络 |
| YanG-1989/m3u Migu.m3u | 11552 | 同样走 gslbserv.itv.cmvideo.cn，本轮 403 |
| ngo5/IPTV | 6428 | 最后提交 2026-08，已陈旧，未测 |

### C. 专项列表

- zhi35 直播中国（景区/城市实景慢直播，79 个）：`https://live.zhi35.com/live-china.m3u`
- zhi35 电台广播（159 个 FM 频道）：`https://live.zhi35.com/radio.m3u`
- YanG-1989 聚合（体育/游戏/影视轮播为主，无央视）：`https://raw.githubusercontent.com/YanG-1989/m3u/main/Gather.m3u`
- Guovin/iptv-api：[26200 stars 的自建聚合工具](https://github.com/Guovin/iptv-api)，适合自部署生成私人源；其官方托管输出已数月未更新，不建议直接引用