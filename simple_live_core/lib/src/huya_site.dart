import 'common/request_pool.dart';
import 'dart:async';
import 'dart:convert';
import 'model/room_category_name.dart';
import 'dart:math';

import 'package:simple_live_core/simple_live_core.dart';
import 'package:simple_live_core/src/common/http_client.dart';
import 'package:simple_live_core/src/common/core_error.dart';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:simple_live_core/src/model/tars/get_cdn_token_ex_req.dart';
import 'package:simple_live_core/src/model/tars/get_cdn_token_ex_resp.dart';
import 'package:simple_live_core/src/model/tars/huya_user_id.dart';
import 'package:tars_dart/tars/net/base_tars_http.dart';

class HuyaSite implements LiveSite {
  static const baseUrl = "https://m.huya.com/";
  final String kUserAgent =
      "Mozilla/5.0 (Linux; Android 11; Pixel 5) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/90.0.4430.91 Mobile Safari/537.36 Edg/117.0.0.0";

  static const String HYSDK_UA =
      "HYSDK(Windows, 30000002)_APP(pc_exe&7060000&official)_SDK(trans&2.32.3.5646)";

  static Map<String, String> requestHeaders =  {
      'Origin': 'https://www.huya.com',
      'Referer': 'https://www.huya.com/',
      'User-Agent': HYSDK_UA,
  };

  final BaseTarsHttp tupClient =
      BaseTarsHttp(
          "https://wup.huya.com",
          "liveui",
          timeOut: 6,
          headers: requestHeaders,
        )
        ..dio.options.sendTimeout = const Duration(seconds: 6)
        ..dio.options.receiveTimeout = const Duration(seconds: 6);
  final Map<String, Future<String>> _tokenRequests = {};

  String? playUserAgent;
  @override
  String id = "huya";

  @override
  String name = "虎牙直播";

  @override
  LiveDanmaku getDanmaku() => HuyaDanmaku();

  @override
  Future<dynamic> resolveDanmakuData(LiveRoomDetail detail) async =>
      detail.danmakuData;

  @override
  void prefetchRoom(String roomId) {}

  @override
  Future<List<LiveCategory>> getCategores() async {
    List<LiveCategory> categories = [
      LiveCategory(id: "1", name: "网游", children: []),
      LiveCategory(id: "2", name: "单机", children: []),
      LiveCategory(id: "8", name: "娱乐", children: []),
      LiveCategory(id: "3", name: "手游", children: []),
    ];

    for (var item in categories) {
      var items = await getSubCategores(item.id);
      item.children.addAll(items);
    }
    return categories;
  }

  Future<List<LiveSubCategory>> getSubCategores(String id) async {
    var result = await HttpClient.instance.getJson(
      "https://live.cdn.huya.com/liveconfig/game/bussLive",
      queryParameters: {"bussType": id},
    );

    List<LiveSubCategory> subs = [];
    for (var item in result["data"]) {
      var gid = "";

      if (item["gid"] is Map) {
        gid = item["gid"]["value"].toString().split(",").first;
      } else if (item["gid"] is double) {
        gid = item["gid"].toInt().toString();
      } else if (item["gid"] is int) {
        gid = item["gid"].toString();
      } else {
        gid = item["gid"].toString();
      }

      var subCategory = LiveSubCategory(
        id: gid,
        name: item["gameFullName"].toString(),
        parentId: id,
        pic: "https://huyaimg.msstatic.com/cdnimage/game/$gid-MS.jpg",
      );
      subs.add(subCategory);
    }

    return subs;
  }

  @override
  Future<LiveCategoryResult> getCategoryRooms(
    LiveSubCategory category, {
    int page = 1,
  }) async {
    var resultText = await HttpClient.instance.getJson(
      "https://www.huya.com/cache.php",
      queryParameters: {
        "m": "LiveList",
        "do": "getLiveListByPage",
        "tagAll": 0,
        "gameId": category.id,
        "page": page,
      },
    );
    var result = json.decode(resultText);
    var items = <LiveRoomItem>[];
    for (var item in result["data"]["datas"]) {
      var cover = item["screenshot"].toString();
      if (!cover.contains("?")) {
        cover += "?x-oss-process=style/w338_h190&";
      }
      var title = item["introduction"]?.toString() ?? "";
      if (title.isEmpty) {
        title = item["roomName"]?.toString() ?? "";
      }

      var roomItem = LiveRoomItem(
        roomId: item["profileRoom"].toString(),
        title: title,
        cover: cover,
        userName: item["nick"].toString(),
        online: int.tryParse(item["totalCount"].toString()) ?? 0,
      );
      items.add(roomItem);
    }
    var hasMore = result["data"]["page"] < result["data"]["totalPage"];
    return LiveCategoryResult(hasMore: hasMore, items: items);
  }

  @override
  Future<List<LivePlayQuality>> getPlayQualites({
    required LiveRoomDetail detail,
  }) {
    List<LivePlayQuality> qualities = <LivePlayQuality>[];
    var urlData = detail.data as HuyaUrlDataModel;
    if (urlData.bitRates.isEmpty) {
      urlData.bitRates = [
        HuyaBitRateModel(name: "原画", bitRate: 0),
        HuyaBitRateModel(name: "高清", bitRate: 2000),
      ];
    }
    for (var item in urlData.bitRates) {
      qualities.add(
        LivePlayQuality(
          data: {
            "urls": urlData.lines,
            "bitRate": item.bitRate,
            // 虎牙 14000 档也提供原生 AVC 2K；内置 mpv 可直接解码，
            // 不必为它走 HEVC FLV 私有封装或等待 HLS 分片。
            "codec": item.codecType == 1 && item.bitRate != 14000 ? 265 : 264,
          },
          quality: item.name,
          frameRate: item.frameRate,
        ),
      );
    }

    return Future.value(qualities);
  }

  // 每次访问播放虎牙都需要获取一次，不太合理，倾向于在客户端获取保存替换
  Future<String> getHuYaUA() async {
    if (playUserAgent != null) {
      return playUserAgent!;
    }
    try {
      var result = await HttpClient.instance.getJson(
        "https://github.iill.moe/xiaoyaocz/dart_simple_live/master/assets/play_config.json",
        queryParameters: {"ts": DateTime.now().millisecondsSinceEpoch},
      );
      playUserAgent = json.decode(result)['huya']['user_agent'];
    } catch (e) {
      CoreLog.error(e);
    }
    return playUserAgent ?? HYSDK_UA;
  }

  @override
  Future<LivePlayUrl> getPlayUrls({
    required LiveRoomDetail detail,
    required LivePlayQuality quality,
  }) async {
    var ls = <String>[];
    final lines = List<HuyaLineModel>.from(quality.data["urls"]);
    if (quality.data["codec"] == 265) {
      // 内置解复用器不支持虎牙 codec-id 12 的私有 HEVC FLV。
      // 只构造 HLS，不让起播等无关 FLV 的 WUP 鉴权（最长 8 秒）。
      final urls = await Future.wait(lines
          .where((line) => line.lineType == HuyaLineType.hls)
          .map((line) => getPlayUrl(line, quality.data["bitRate"], codec: 265)));
      return _selectHevcHls(urls);
    }
    final resolved = await Future.wait<String>(
      lines.map<Future<String>>((line) async {
        try {
          var url = await getPlayUrl(
            line,
            quality.data["bitRate"],
            codec: quality.data["codec"] ?? 264,
          );
          return url;
        } catch (e) {
          CoreLog.error(e);
          return "";
        }
      }),
    );
    for (var url in resolved) {
      if (url.isNotEmpty && !ls.contains(url)) ls.add(url);
    }
    // 最新UA需要额外验证，此方法暂时弃用
    // var ua = await getHuYaUA();
    return LivePlayUrl(urls: ls, headers: {"user-agent": HYSDK_UA});
  }

  Future<LivePlayUrl> _selectHevcHls(List<String> urls) async {
    if (urls.isEmpty) throw StateError('虎牙当前画质未提供 HLS 线路');
    final selected = Completer<String?>();
    final cancel = CancelToken();
    final rejected = <String>{};
    var permissionDenied = false;
    var remaining = urls.length;
    // O(n) 小清单请求；首个有效响应立即交给播放器，不等最慢 CDN。
    for (final url in urls) {
      unawaited(() async {
        try {
          final text = (await HttpClient.instance.getText(
            url,
            // 与原生播放器的清单 GET 保持一致，避免 CDN 返回不同缓存响应。
            header: {"user-agent": HYSDK_UA, "Range": "bytes=0-"},
            cancel: cancel,
          )).trimLeft();
          final hasSegments = text.contains('#EXTINF:') ||
              text.contains('#EXT-X-STREAM-INF:');
          final hasUri = text.split('\n').any((line) =>
              line.trim().isNotEmpty && !line.trimLeft().startsWith('#'));
          if (text.startsWith('#EXTM3U') && hasSegments && hasUri) {
            if (!selected.isCompleted) selected.complete(url);
          } else {
            rejected.add(url);
          }
        } catch (e) {
          if (e is CoreError && (e.statusCode == 401 || e.statusCode == 403)) {
            permissionDenied = true;
          }
          rejected.add(url);
        } finally {
          if (--remaining == 0 && !selected.isCompleted) selected.complete(null);
        }
      }());
    }
    String? winner;
    try {
      // 失效线路不再逐条占用播放器的 15 秒起播看门狗。
      winner = await selected.future.timeout(
        const Duration(seconds: 2),
        onTimeout: () => null,
      );
    } finally {
      cancel.cancel('HLS selection finished');
    }
    if (winner == null) {
      throw StateError(permissionDenied
          ? '平台拒绝此画质，可能需要 VIP 播放权限，请切换 2K 或在官方客户端验证权限'
          : '虎牙当前画质线路暂不可用，请切换画质或重试');
    }
    return LivePlayUrl(
      urls: [winner, ...urls.where((url) => url != winner && !rejected.contains(url))],
      headers: {"user-agent": HYSDK_UA},
    );
  }

  Future<String> getPlayUrl(
    HuyaLineModel line,
    int bitRate, {
    int codec = 264,
  }) async {
    // 原生 FLV 鉴权用于持续连接，页面鉴权仅作为接口不可用时的后备。
    var antiCode = line.lineType == HuyaLineType.hls
        ? line.hlsAntiCode
        : line.flvAntiCode;
    if (line.lineType == HuyaLineType.flv) {
      try {
        // When H5 fallback antiCode is already available, bound WUP token wait
        // so slow auth does not block stream startup for 8 seconds.
        final token = await _getPlaybackToken(
          line.streamName,
          timeout: line.flvAntiCode.isNotEmpty
              ? const Duration(milliseconds: 2500)
              : const Duration(seconds: 6),
        );
        if (token.isNotEmpty) antiCode = token;
      } catch (e) {
        CoreLog.error('虎牙原生鉴权失败，使用页面后备：${e.runtimeType}');
      }
    }
    if (antiCode.isEmpty) {
      throw StateError('虎牙当前线路缺少播放鉴权');
    }
    antiCode = buildAntiCode(line.streamName, line.presenterUid, antiCode);
    var extension = line.lineType == HuyaLineType.hls ? 'm3u8' : 'flv';
    // 4K 等 HEVC 档位没有对应的 AVC 流，必须使用平台声明的编码。
    // 部分 HEVC CDN 的明文 HTTP 地址不能起播，使用同源 HTTPS。
    final base = codec == 265
        ? line.line.replaceFirst(RegExp(r'^http:'), 'https:')
        : line.line;
    var url = '$base/${line.streamName}.$extension?$antiCode&codec=$codec';
    if (bitRate > 0) {
      url += "&ratio=$bitRate";
    }
    return url;
  }

  // 只共享正在进行的请求，后续恢复重新取得凭据，不永久缓存过期令牌。
  Future<String> _getPlaybackToken(
    String stream, {
    Duration timeout = const Duration(seconds: 6),
  }) async {
    final pending = _tokenRequests[stream];
    if (pending != null) return pending;
    final request = getCndTokenInfoEx(stream).timeout(timeout);
    _tokenRequests[stream] = request;
    try {
      return await request;
    } finally {
      if (identical(_tokenRequests[stream], request)) {
        _tokenRequests.remove(stream);
      }
    }
  }

  // 构造 anticode, python转写
  /// [stream] streamname [presenterUid] 用户id [antiCode] 页面anti
  ///
  /// return ture anticode
  String buildAntiCode(String stream, int presenterUid, String antiCode) {
    var mapAnti = Uri(query: antiCode).queryParametersAll;
    if (!mapAnti.containsKey("fm")) {
      return antiCode;
    }

    var ctype = mapAnti["ctype"]?.first ?? "huya_pc_exe";
    var platformId = int.tryParse(mapAnti["t"]?.first ?? "100") ?? 100;

    bool isWap = platformId == 103;
    var clacStartTime = DateTime.now().millisecondsSinceEpoch;

    CoreLog.i(
      "using $presenterUid | ctype-{$ctype} | platformId - {$platformId} | isWap - {$isWap} | $clacStartTime",
    );

    var seqId = presenterUid + clacStartTime;
    final secretHash =
        md5.convert(utf8.encode('$seqId|$ctype|$platformId')).toString();

    final convertUid = rotl64(presenterUid);
    final calcUid = isWap ? presenterUid : convertUid;
    final fm = Uri.decodeComponent(mapAnti['fm']!.first);
    final secretPrefix = utf8.decode(base64.decode(fm)).split('_').first;
    var wsTime = mapAnti['wsTime']!.first;
    final secretStr =
        '${secretPrefix}_${calcUid}_${stream}_${secretHash}_$wsTime';

    final wsSecret = md5.convert(utf8.encode(secretStr)).toString();

    final rnd = Random();
    final ct =
        ((int.parse(wsTime, radix: 16) + rnd.nextDouble()) * 1000).toInt();
    final uuid = (((ct % 1e10) + rnd.nextDouble()) * 1e3 % 0xffffffff)
        .toInt()
        .toString();
    final Map<String, dynamic> antiCodeRes = {
      'wsSecret': wsSecret,
      'wsTime': wsTime,
      'seqid': seqId,
      'ctype': ctype,
      'ver': '1',
      'fs': mapAnti['fs']!.first,
      'fm': Uri.encodeComponent(mapAnti['fm']!.first),
      't': platformId,
    };
    if (isWap) {
      antiCodeRes.addAll({'uid': presenterUid, 'uuid': uuid});
    } else {
      antiCodeRes['u'] = convertUid;
    }

    return antiCodeRes.entries.map((e) => '${e.key}=${e.value}').join('&');
  }

  /// return sFlvToken
  Future<String> getCndTokenInfoEx(String stream) async {
    var func = "getCdnTokenInfoEx";
    var tid = HuyaUserId();
    tid.sHuYaUA = "pc_exe&7060000&official";
    var tReq = GetCdnTokenExReq();
    tReq.tId = tid;
    tReq.sStreamName = stream;
    var resp = await tupClient.tupRequest(func, tReq, GetCdnTokenExResp());
    return resp.sFlvToken;
  }

  @override
  Future<LiveCategoryResult> getRecommendRooms({int page = 1}) async {
    var resultText = await HttpClient.instance.getJson(
      "https://www.huya.com/cache.php",
      queryParameters: {
        "m": "LiveList",
        "do": "getLiveListByPage",
        "tagAll": 0,
        "page": page,
      },
    );
    var result = json.decode(resultText);
    var items = <LiveRoomItem>[];
    for (var item in result["data"]["datas"]) {
      var cover = item["screenshot"].toString();
      if (!cover.contains("?")) {
        cover += "?x-oss-process=style/w338_h190&";
      }
      var title = item["introduction"]?.toString() ?? "";
      if (title.isEmpty) {
        title = item["roomName"]?.toString() ?? "";
      }

      var roomItem = LiveRoomItem(
        roomId: item["profileRoom"].toString(),
        title: title,
        cover: cover,
        userName: item["nick"].toString(),
        online: int.tryParse(item["totalCount"].toString()) ?? 0,
      );
      items.add(roomItem);
    }
    var hasMore = result["data"]["page"] < result["data"]["totalPage"];
    return LiveCategoryResult(hasMore: hasMore, items: items);
  }

  @override
  Future<LiveRoomDetail> getRoomDetail({required String roomId}) =>
      _roomRequests.run(roomId, () => _loadRoomDetail(roomId));

  final _roomRequests = InFlightRequests<LiveRoomDetail>();

  @override
  Future<LiveRoomDetail> refreshRoomDetail({required String roomId}) {
    _roomRequests.invalidate(roomId);
    return getRoomDetail(roomId: roomId);
  }

  Future<LiveRoomDetail> _loadRoomDetail(String roomId) async {
    try {
      return await _getRoomDetailViaApi(roomId);
    } catch (e) {
      // 接口字段变化或风控时退回页面解析，保证功能不中断。
      CoreLog.d('虎牙 JSON 详情失败，回退页面解析：${e.runtimeType}');
      return _getRoomDetailViaHtml(roomId);
    }
  }

  /// 走 mp.huya.com 的 JSON 接口：17KB / ~0.3s，
  /// 比拉 m.huya.com 整个 HTML（59KB / ~0.6s）再正则解析快一半。
  Future<Map> _getProfileRoom(
    String roomId, {
    Duration? receiveTimeout,
    Duration? sendTimeout,
  }) async {
    final result = await HttpClient.instance.getJson(
      "https://mp.huya.com/cache.php",
      queryParameters: {
        "m": "Live",
        "do": "profileRoom",
        "roomid": roomId,
        "showSecret": "1",
      },
      header: {
        "user-agent": kUserAgent,
        "referer": "https://www.huya.com/$roomId",
      },
      receiveTimeout: receiveTimeout,
      sendTimeout: sendTimeout,
    );
    final data = result is Map ? result["data"] : null;
    if (data is! Map) {
      throw CoreError('虎牙接口未返回房间数据', kind: CoreErrorKind.parse);
    }
    return data;
  }

  Future<LiveRoomDetail> _getRoomDetailViaApi(String roomId) async {
    final data = await _getProfileRoom(roomId);
    final live = (data["liveData"] as Map?) ?? const {};
    final profile = (data["profileInfo"] as Map?) ?? const {};
    final stream = (data["stream"] as Map?) ?? const {};
    final isLive = data["liveStatus"]?.toString() == "ON";

    if (!isLive) {
      return LiveRoomDetail(
        roomId: live["profileRoom"]?.toString() ?? roomId,
        title:
            live["introduction"]?.toString() ??
            live["roomName"]?.toString() ??
            '',
        cover: live["screenshot"]?.toString() ?? '',
        userName: profile["nick"]?.toString() ?? '',
        userAvatar: profile["avatar180"]?.toString() ?? '',
        online: 0,
        status: false,
        url: 'https://www.huya.com/$roomId',
        categoryId: live["gameId"]?.toString(),
        categoryName: firstCategoryName([
          live["gameFullName"],
          live["gameHostName"],
        ]),
      );
    }

    final streamList = (stream["baseSteamInfoList"] as List?) ?? const [];
    final lines = <HuyaLineModel>[];
    for (final item in streamList) {
      if (item is! Map) continue;
      final flvUrl = item["sFlvUrl"]?.toString() ?? "";
      final streamName = item["sStreamName"]?.toString() ?? "";
      if (flvUrl.isEmpty || streamName.isEmpty) continue;
      lines.add(
        HuyaLineModel(
          line: flvUrl,
          lineType: HuyaLineType.flv,
          flvAntiCode: item["sFlvAntiCode"]?.toString() ?? "",
          hlsAntiCode: item["sHlsAntiCode"]?.toString() ?? "",
          streamName: streamName,
          cdnType: item["sCdnType"]?.toString() ?? "",
          presenterUid: item["lPresenterUid"] ?? 0,
        ),
      );
    }
    // 保留 FLV 优先顺序，追加 HLS 作为断流后的备用运输方式。
    for (final item in streamList) {
      if (item is! Map) continue;
      final hlsUrl = item["sHlsUrl"]?.toString() ?? "";
      final hlsAntiCode = item["sHlsAntiCode"]?.toString() ?? "";
      final streamName = item["sStreamName"]?.toString() ?? "";
      if (hlsUrl.isEmpty || hlsAntiCode.isEmpty || streamName.isEmpty) {
        continue;
      }
      lines.add(
        HuyaLineModel(
          line: hlsUrl,
          lineType: HuyaLineType.hls,
          flvAntiCode: item["sFlvAntiCode"]?.toString() ?? "",
          hlsAntiCode: hlsAntiCode,
          streamName: streamName,
          cdnType: item["sCdnType"]?.toString() ?? "",
          presenterUid: item["lPresenterUid"] ?? 0,
        ),
      );
    }
    if (lines.isEmpty) throw StateError('虎牙接口未返回可用线路');

    final bitRates = <HuyaBitRateModel>[];
    final rawRates = live["bitRateInfo"];
    if (rawRates is String && rawRates.isNotEmpty) {
      for (final item in json.decode(rawRates) as List) {
        if (item is! Map) continue;
        final name = item["sDisplayName"]?.toString() ?? "";
        if (name.isEmpty || name.contains("HDR")) continue;
        bitRates.add(
          HuyaBitRateModel(
            bitRate: item["iBitRate"] ?? 0,
            name: name,
            codecType: item["iCodecType"] ?? 0,
            frameRate: metadataFrameRate(item),
          ),
        );
      }
    }

    final firstLine = streamList.isNotEmpty && streamList.first is Map
        ? streamList.first as Map
        : const {};

    return LiveRoomDetail(
      categoryId: live["gameId"]?.toString(),
      categoryName: firstCategoryName([
        live["gameFullName"],
        live["gameHostName"],
      ]),
      cover: live["screenshot"]?.toString() ?? '',
      online: live["userCount"] ?? 0,
      roomId: live["profileRoom"]?.toString() ?? roomId,
      title:
          live["introduction"]?.toString() ??
          live["roomName"]?.toString() ??
          '',
      userName: profile["nick"]?.toString() ?? '',
      userAvatar: profile["avatar180"]?.toString() ?? '',
      introduction: live["introduction"]?.toString() ?? '',
      notice: data["welcomeText"]?.toString() ?? '',
      status: true,
      data: HuyaUrlDataModel(
        url: '',
        lines: lines,
        bitRates: bitRates,
        uid: getUid(t: 13, e: 10),
      ),
      danmakuData: HuyaDanmakuArgs(
        ayyuid: live["yyid"] ?? profile["yyid"] ?? 0,
        topSid: firstLine["lChannelId"] ?? 0,
        subSid: firstLine["lSubChannelId"] ?? 0,
      ),
      url: "https://www.huya.com/$roomId",
    );
  }

  Future<LiveRoomDetail> _getRoomDetailViaHtml(String roomId) async {
    var roomInfo = await _getRoomInfo(roomId);
    final status = int.tryParse(
      roomInfo['roomInfo']['eLiveStatus']?.toString() ?? '',
    );
    if (status == null) throw StateError('虎牙房间未返回直播状态');
    if (status != 2) {
      // Stream info and liveLineUrl are commonly absent after shutdown.
      final live = roomInfo['roomInfo']['tLiveInfo'];
      final profile = roomInfo['roomInfo']['tProfileInfo'];
      return LiveRoomDetail(
        roomId: live?['lProfileRoom']?.toString() ?? roomId,
        title:
            live?['sIntroduction']?.toString() ??
            live?['sRoomName']?.toString() ??
            '',
        cover: live?['sScreenshot']?.toString() ?? '',
        userName: profile?['sNick']?.toString() ?? '',
        userAvatar: profile?['sAvatar180']?.toString() ?? '',
        online: 0,
        status: false,
        url: 'https://www.huya.com/$roomId',
        categoryId: live?['iGameId']?.toString(),
        categoryName: firstCategoryName([
          live?['sGameFullName'],
          live?['sGameName'],
        ]),
      );
    }
    var tLiveInfo = roomInfo["roomInfo"]["tLiveInfo"];
    var tProfileInfo = roomInfo["roomInfo"]["tProfileInfo"];

    var title = tLiveInfo["sIntroduction"]?.toString() ?? "";
    if (title.isEmpty) {
      title = tLiveInfo["sRoomName"]?.toString() ?? "";
    }
    var huyaLines = <HuyaLineModel>[];
    var huyaBiterates = <HuyaBitRateModel>[];
    //读取可用线路
    var lines = tLiveInfo["tLiveStreamInfo"]["vStreamInfo"]["value"];
    for (var item in lines) {
      if ((item["sFlvUrl"]?.toString() ?? "").isNotEmpty) {
        huyaLines.add(
          HuyaLineModel(
            line: item["sFlvUrl"].toString(),
            lineType: HuyaLineType.flv,
            flvAntiCode: item["sFlvAntiCode"]?.toString() ?? "",
            hlsAntiCode: item["sHlsAntiCode"]?.toString() ?? "",
            streamName: item["sStreamName"].toString(),
            cdnType: item["sCdnType"].toString(),
            presenterUid: item["lPresenterUid"] ?? roomInfo["topSid"] ?? 0,
          ),
        );
      }
    }
    // 保留 FLV 优先顺序，追加页面提供的 HLS 作为断流后的备用运输方式。
    for (var item in lines) {
      if ((item["sHlsUrl"]?.toString() ?? "").isEmpty ||
          (item["sHlsAntiCode"]?.toString() ?? "").isEmpty) {
        continue;
      }
      huyaLines.add(
        HuyaLineModel(
          line: item["sHlsUrl"].toString(),
          lineType: HuyaLineType.hls,
          flvAntiCode: item["sFlvAntiCode"]?.toString() ?? "",
          hlsAntiCode: item["sHlsAntiCode"].toString(),
          streamName: item["sStreamName"].toString(),
          cdnType: item["sCdnType"].toString(),
          presenterUid: item["lPresenterUid"] ?? roomInfo["topSid"] ?? 0,
        ),
      );
    }

    //清晰度
    var biterates = tLiveInfo["tLiveStreamInfo"]["vBitRateInfo"]["value"];
    for (var item in biterates) {
      var name = item["sDisplayName"].toString();
      if (name.contains("HDR")) {
        continue;
      }
      huyaBiterates.add(
        HuyaBitRateModel(
          bitRate: item["iBitRate"],
          name: name,
          codecType: item["iCodecType"] ?? 0,
          frameRate: metadataFrameRate(item),
        ),
      );
    }

    var topSid = roomInfo["topSid"];
    var subSid = roomInfo["subSid"];

    return LiveRoomDetail(
      categoryId: tLiveInfo["iGameId"]?.toString(),
      categoryName: firstCategoryName([
        tLiveInfo['sGameFullName'],
        tLiveInfo['sGameName'],
      ]),
      cover: tLiveInfo["sScreenshot"].toString(),
      online: tLiveInfo["lTotalCount"],
      roomId: tLiveInfo["lProfileRoom"].toString(),
      title: title,
      userName: tProfileInfo["sNick"].toString(),
      userAvatar: tProfileInfo["sAvatar180"].toString(),
      introduction: tLiveInfo["sIntroduction"].toString(),
      notice: roomInfo["welcomeText"].toString(),
      status: status == 2,
      data: HuyaUrlDataModel(
        url:
            "https:${utf8.decode(base64.decode(roomInfo["roomProfile"]["liveLineUrl"].toString()))}",
        lines: huyaLines,
        bitRates: huyaBiterates,
        uid: getUid(t: 13, e: 10),
      ),
      danmakuData: HuyaDanmakuArgs(
        ayyuid: tLiveInfo["lYyid"] ?? 0,
        topSid: topSid ?? 0,
        subSid: subSid ?? 0,
      ),
      url: "https://www.huya.com/$roomId",
    );
  }

  Future<Map> _getRoomInfo(
    String roomId, {
    Duration? receiveTimeout,
    Duration? sendTimeout,
  }) async {
    var resultText = await HttpClient.instance.getText(
      "https://m.huya.com/$roomId",
      queryParameters: {},
      header: {"user-agent": kUserAgent},
      receiveTimeout: receiveTimeout,
      sendTimeout: sendTimeout,
    );
    var text = RegExp(
      r"window\.HNF_GLOBAL_INIT.=.\{[\s\S]*?\}[\s\S]*?</script>",
      multiLine: false,
    ).firstMatch(resultText)?.group(0);
    if (text == null) {
      throw CoreError('虎牙页面未包含房间数据', kind: CoreErrorKind.parse);
    }
    var jsonText = text
        .replaceAll(RegExp(r"window\.HNF_GLOBAL_INIT.=."), '')
        .replaceAll("</script>", "")
        .replaceAllMapped(RegExp(r'function.*?\(.*?\).\{[\s\S]*?\}'), (match) {
      return '""';
    });

    final dynamic jsonObj;
    try {
      jsonObj = json.decode(jsonText);
    } on FormatException catch (e) {
      throw CoreError('虎牙页面房间数据解析失败', kind: CoreErrorKind.parse, cause: e);
    }
    if (jsonObj is! Map) {
      throw CoreError('虎牙页面房间数据格式异常', kind: CoreErrorKind.parse);
    }
    var topSid = int.tryParse(
      RegExp(r'lChannelId":([0-9]+)').firstMatch(resultText)?.group(1) ?? "0",
    );
    var subSid = int.tryParse(
      RegExp(r'lSubChannelId":([0-9]+)').firstMatch(resultText)?.group(1) ??
          "0",
    );
    jsonObj["topSid"] = topSid;
    jsonObj["subSid"] = subSid;
    return jsonObj;
  }

  @override
  Future<LiveSearchRoomResult> searchRooms(
    String keyword, {
    int page = 1,
  }) async {
    var resultText = await HttpClient.instance.getJson(
      "https://search.cdn.huya.com/",
      queryParameters: {
        "m": "Search",
        "do": "getSearchContent",
        "q": keyword,
        "uid": 0,
        "v": 4,
        "typ": -5,
        "livestate": 0,
        "rows": 20,
        "start": (page - 1) * 20,
      },
    );
    var result = json.decode(resultText);
    var items = <LiveRoomItem>[];
    for (var item in result["response"]["3"]["docs"]) {
      var cover = item["game_screenshot"].toString();
      if (!cover.contains("?")) {
        cover += "?x-oss-process=style/w338_h190&";
      }

      var title = item["game_introduction"]?.toString() ?? "";
      if (title.isEmpty) {
        title = item["game_roomName"]?.toString() ?? "";
      }

      var roomItem = LiveRoomItem(
        roomId: item["room_id"].toString(),
        title: title,
        cover: cover,
        userName: item["game_nick"].toString(),
        online: int.tryParse(item["game_total_count"].toString()) ?? 0,
      );
      items.add(roomItem);
    }
    var hasMore = result["response"]["3"]["numFound"] > (page * 20);
    return LiveSearchRoomResult(hasMore: hasMore, items: items);
  }

  @override
  Future<LiveSearchAnchorResult> searchAnchors(
    String keyword, {
    int page = 1,
  }) async {
    var resultText = await HttpClient.instance.getJson(
      "https://search.cdn.huya.com/",
      queryParameters: {
        "m": "Search",
        "do": "getSearchContent",
        "q": keyword,
        "uid": 0,
        "v": 1,
        "typ": -5,
        "livestate": 0,
        "rows": 20,
        "start": (page - 1) * 20,
      },
    );
    var result = json.decode(resultText);
    var items = <LiveAnchorItem>[];
    for (var item in result["response"]["1"]["docs"]) {
      var anchorItem = LiveAnchorItem(
        roomId: item["room_id"].toString(),
        avatar: item["game_avatarUrl180"].toString(),
        userName: item["game_nick"].toString(),
        liveStatus: item["gameLiveOn"],
      );
      items.add(anchorItem);
    }
    var hasMore = result["response"]["1"]["numFound"] > (page * 20);
    return LiveSearchAnchorResult(hasMore: hasMore, items: items);
  }

  @override
  bool get supportsFollowStatusBatch => false;

  @override
  Future<Map<String, LiveFollowStatus>> getFollowStatusBatch({
    required List<String> roomIds,
  }) async =>
      const {};

  @override
  Future<LiveFollowStatus> getFollowStatus({required String roomId}) async {
    if (runtimeType != HuyaSite) {
      final isLive = await getLiveStatus(roomId: roomId);
      return LiveFollowStatus(isLive: isLive, needsDetailFallback: true);
    }
    try {
      final room = await _getProfileRoom(
        roomId,
        receiveTimeout: const Duration(milliseconds: 2500),
        sendTimeout: const Duration(milliseconds: 2500),
      ).timeout(const Duration(seconds: 3));
      final liveStatus = room['liveStatus']?.toString();
      if (liveStatus == 'ON' || liveStatus == 'OFF') {
        final isLive = liveStatus == 'ON';
        final live = (room['liveData'] as Map?) ?? const {};
        final resolved = live['profileRoom']?.toString().trim();
        final validResolved =
            resolved != null && resolved.isNotEmpty && resolved != '0'
                ? resolved
                : null;
        final onlineVal =
            int.tryParse('${live['userCount'] ?? live['totalCount'] ?? ''}') ??
                0;
        final rawStart = live['startTime']?.toString().trim();
        final showTime = isLive &&
                rawStart != null &&
                RegExp(r'^[1-9]\d*$').hasMatch(rawStart)
            ? rawStart
            : null;
        final intro = live['introduction']?.toString() ?? '';
        final title = intro.isNotEmpty ? intro : live['roomName']?.toString();
        return LiveFollowStatus(
          isLive: isLive,
          resolvedRoomId: validResolved,
          online: isLive && onlineVal > 0 ? onlineVal : null,
          categoryName: firstCategoryName([
            live['gameFullName'],
            live['gameHostName'],
          ]),
          showTime: showTime,
          title: title,
          needsDetailFallback: false,
        );
      }
    } catch (error) {
      if (error is CoreError && error.kind == CoreErrorKind.cancelled) {
        rethrow;
      }
      CoreLog.error(error);
    }

    final room = await _getRoomInfo(
      roomId,
      receiveTimeout: const Duration(milliseconds: 3500),
      sendTimeout: const Duration(milliseconds: 3500),
    );
    final roomInfo = room['roomInfo'] is Map ? room['roomInfo'] as Map : null;
    final status = int.tryParse('${roomInfo?["eLiveStatus"]}');
    if (status == null) {
      throw CoreError('虎牙房间未返回直播状态', kind: CoreErrorKind.parse);
    }
    final isLive = status == 2;
    final tLiveInfo =
        roomInfo?['tLiveInfo'] is Map ? roomInfo!['tLiveInfo'] as Map : null;
    final tProfileInfo = roomInfo?['tProfileInfo'] is Map
        ? roomInfo!['tProfileInfo'] as Map
        : null;
    final resolved =
        (tLiveInfo?['lProfileRoom'] ?? tProfileInfo?['lProfileRoom'])
            ?.toString()
            .trim();
    final validResolved =
        resolved != null && resolved.isNotEmpty && resolved != '0'
            ? resolved
            : null;
    final onlineVal = int.tryParse('${tLiveInfo?['lTotalCount'] ?? ''}') ?? 0;
    final rawStart = tLiveInfo?['lStartTime']?.toString().trim();
    final showTime = isLive &&
            rawStart != null &&
            RegExp(r'^[1-9]\d*$').hasMatch(rawStart)
        ? rawStart
        : null;
    final intro = tLiveInfo?['sIntroduction']?.toString() ?? '';
    final title = intro.isNotEmpty ? intro : tLiveInfo?['sRoomName']?.toString();
    return LiveFollowStatus(
      isLive: isLive,
      resolvedRoomId: validResolved,
      online: isLive && onlineVal > 0 ? onlineVal : null,
      categoryName: firstCategoryName([
        tLiveInfo?['sGameFullName'],
        tLiveInfo?['sGameName'],
        tLiveInfo?['sGameHostName'],
      ]),
      showTime: showTime,
      title: title,
      needsDetailFallback: false,
    );
  }

  @override
  Future<bool> getLiveStatus({required String roomId}) async {
    try {
      final room = await _getProfileRoom(roomId)
          .timeout(const Duration(seconds: 3));
      switch (room['liveStatus']) {
        case 'ON':
          return true;
        case 'OFF':
          return false;
      }
    } catch (error) {
      CoreLog.error(error);
    }
    final room = await _getRoomInfo(roomId);
    final status = int.tryParse('${room["roomInfo"]?["eLiveStatus"]}');
    if (status == null) throw StateError('虎牙房间未返回直播状态');
    return status == 2;
  }

  /// 匿名登录获取uid
  Future<String> getAnonymousUid() async {
    var result = await HttpClient.instance.postJson(
      "https://udblgn.huya.com/web/anonymousLogin",
      data: {
        "appId": 5002,
        "byPass": 3,
        "context": "",
        "version": "2.4",
        "data": {},
      },
      header: {"user-agent": kUserAgent},
    );
    return result["data"]["uid"].toString();
  }

  int rotl64(int t) {
    final low = t & 0xFFFFFFFF;
    final rotatedLow =
    ((low << 8) | (low >> 24)) & 0xFFFFFFFF;
    final high = t & ~0xFFFFFFFF;
    return high | rotatedLow;
  }

  String getUUid() {
    var currentTime = DateTime.now().millisecondsSinceEpoch;
    var randomValue = Random().nextInt(4294967295);
    var result = (currentTime % 10000000000 * 1000 + randomValue) % 4294967295;
    return result.toString();
  }

  String getUid({int? t, int? e}) {
    var n = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz"
        .split("");
    var o = List.filled(36, '');
    if (t != null) {
      for (var i = 0; i < t; i++) {
        o[i] = n[Random().nextInt(e ?? n.length)];
      }
    } else {
      o[8] = o[13] = o[18] = o[23] = "-";
      o[14] = "4";
      for (var i = 0; i < 36; i++) {
        if (o[i].isEmpty) {
          var r = Random().nextInt(16);
          o[i] = n[19 == i ? 3 & r | 8 : r];
        }
      }
    }
    return o.join("");
  }

  // String getRealUrl(String e) {
  //   //https://github.com/wbt5/real-url/blob/master/huya.py
  //   //使用ChatGPT转换的Dart代码,ChatGPT真好用
  //   List<String> iAndB = e.split('?');
  //   String i = iAndB[0];
  //   String b = iAndB[1];
  //   List<String> r = i.split('/');
  //   String s = r[r.length - 1].replaceAll(RegExp(r'.(flv|m3u8)'), '');
  //   List<String> bs = b.split('&');
  //   List<String> c = [];
  //   c.addAll(bs.take(3));
  //   c.add(bs.skip(3).join("&"));
  //   Map<String, String> n = {};
  //   for (var str in c) {
  //     List<String> keyValue = str.split('=');
  //     n[keyValue[0]] = keyValue[1];
  //   }
  //   String fm = Uri.decodeFull(n['fm'] ?? "").split("&")[0];
  //   String u = utf8.decode(base64Decode(fm));
  //   String p = u.split('_')[0];
  //   String f = (DateTime.now().millisecondsSinceEpoch * 1000).toString();
  //   String l = n['wsTime'] ?? "";
  //   String t = '0';
  //   String h = [p, t, s, f, l].join("_");
  //   String m = md5.convert(utf8.encode(h)).toString();
  //   String y = c[c.length - 1];
  //   String url = "$i?wsSecret=$m&wsTime=$l&u=$t&seqid=$f&$y";
  //   url = url.replaceAll("&ctype=tars_mobile", "");
  //   url = url.replaceAll(RegExp(r"ratio=\d+&"), "");
  //   url = url.replaceAll(RegExp(r"imgplus_\d+"), "imgplus");
  //   return url;
  // }

  String processAnticode(String anticode, String uid, String streamname) {
    // 来源：https://github.com/iceking2nd/real-url/blob/master/huya.py
    // https://github.com/SeaHOH/ykdl/blob/master/ykdl/extractors/huya/live.py
    // 通过ChatGPT转换的Dart代码
    var query = Uri.splitQueryString(anticode);

    query["t"] = "103";
    query["ctype"] = "tars_mobile";

    final wsTime = (DateTime.now().millisecondsSinceEpoch ~/ 1000 + 21600)
        .toRadixString(16);
    final seqId =
        (DateTime.now().millisecondsSinceEpoch + int.parse(uid)).toString();

    final fm = utf8.decode(base64.decode(Uri.decodeComponent(query['fm']!)));
    final wsSecretPrefix = fm.split('_').first;
    final wsSecretHash = md5
        .convert(utf8.encode('$seqId|${query["ctype"]}|${query["t"]}'))
        .toString();
    final wsSecret = md5
        .convert(
          utf8.encode(
            '${wsSecretPrefix}_${uid}_${streamname}_${wsSecretHash}_$wsTime',
          ),
        )
        .toString();

    return Uri(
      queryParameters: {
        "wsSecret": wsSecret,
        "wsTime": wsTime,
        "seqid": seqId,
        "ctype": query["ctype"]!,
        "ver": "1",
        "fs": query["fs"]!,
        // "sphdcdn": query["sphdcdn"] ?? "",
        // "sphdDC": query["sphdDC"] ?? "",
        // "sphd": query["sphd"] ?? "",
        // "exsphd": query["exsphd"] ?? "",
        "dMod": "mseh-0",
        "sdkPcdn": "1_1",
        "uid": uid,
        "uuid": getUUid(),
        "t": query["t"]!,
        "sv": "202411221719",
        "sdk_sid": "1732862566708",
        "a_block": "0",
      },
    ).query;
  }

  @override
  Future<List<LiveSuperChatMessage>> getSuperChatMessage({
    required String roomId,
  }) {
    //尚不支持
    return Future.value([]);
  }
}

class HuyaUrlDataModel {
  final String url;
  final String uid;
  List<HuyaLineModel> lines;
  List<HuyaBitRateModel> bitRates;

  HuyaUrlDataModel({
    required this.bitRates,
    required this.lines,
    required this.url,
    required this.uid,
  });

  @override
  String toString() {
    return json.encode({
      "url": url,
      "uid": uid,
      "lines": lines.map((e) => e.toString()).toList(),
      "bitRates": bitRates.map((e) => e.toString()).toList(),
    });
  }
}

enum HuyaLineType { flv, hls }

class HuyaLineModel {
  final String line;
  final String cdnType;
  final String flvAntiCode;
  final String hlsAntiCode;
  final String streamName;
  final HuyaLineType lineType;
  int bitRate;
  final int presenterUid; // topSid = subSid = presenterUid

  HuyaLineModel({
    required this.line,
    required this.lineType,
    required this.flvAntiCode,
    required this.hlsAntiCode,
    required this.streamName,
    required this.cdnType,
    this.bitRate = 0,
    required this.presenterUid,
  });

  @override
  String toString() {
    return json.encode({
      "line": line,
      "cdnType": cdnType,
      "flvAntiCode": flvAntiCode,
      "hlsAntiCode": hlsAntiCode,
      "streamName": streamName,
      "lineType": lineType.toString(),
      "presenterUid": presenterUid,
    });
  }
}

class HuyaBitRateModel {
  final String name;
  final int bitRate;
  final int codecType;
  final double? frameRate;

  HuyaBitRateModel({
    required this.bitRate,
    required this.name,
    this.codecType = 0,
    this.frameRate,
  });

  @override
  String toString() {
    return json.encode({
      "name": name,
      "bitRate": bitRate,
      "codecType": codecType,
    });
  }
}
