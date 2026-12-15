import 'dart:convert';
import 'dart:math';

import 'package:simple_live_core/simple_live_core.dart';
import 'package:simple_live_core/src/common/http_client.dart';
import 'package:simple_live_core/src/common/platform_identity.dart';
import 'package:crypto/crypto.dart';
import 'package:simple_live_core/src/model/tars/get_cdn_token_ex_req.dart';
import 'package:simple_live_core/src/model/tars/get_cdn_token_ex_resp.dart';
import 'package:simple_live_core/src/model/tars/huya_message_board.dart';
import 'package:simple_live_core/src/model/tars/huya_user_id.dart';
import 'package:tars_dart/tars/net/base_tars_http.dart';

class HuyaSite implements LiveSite {
  static const baseUrl = "https://m.huya.com/";
  static const Map<int, String> _bussTypeNames = {
    1: "网游",
    2: "单机",
    3: "手游",
    8: "娱乐",
  };
  final String kUserAgent = PlatformIdentity.huyaUserAgent;

  static const String HYSDK_UA = PlatformIdentity.huyaHysdkUserAgent;

  static Map<String, String> requestHeaders = {
    'Origin': baseUrl,
    'Referer': baseUrl,
    'User-Agent': HYSDK_UA,
  };

  // 注意：BaseTarsHttp 构造时会把 headers 固化进 Dio 配置，
  // 注入 Cookie 后必须重建 tup 客户端，仅改静态 Map 不会生效
  BaseTarsHttp tupClient = BaseTarsHttp(
    "http://wup.huya.com",
    "liveui",
    headers: requestHeaders,
  );
  BaseTarsHttp messageBoardClient = BaseTarsHttp(
    "http://wup.huya.com",
    "wupui",
    headers: requestHeaders,
  );

  /// 可选的自定义 Cookie（登录态，用于解锁会员清晰度挡位）
  String customCookie = '';

  String? playUserAgent;
  DateTime? _lastHeadlineEmptyLogAt;

  /// 注入自定义 Cookie：同步写入 wup 请求头与播放请求头；
  /// 空字符串表示清除登录态
  void setCustomCookie(String cookie) {
    customCookie = cookie.trim();
    requestHeaders.remove('cookie');
    if (customCookie.isNotEmpty) {
      requestHeaders['cookie'] = customCookie;
    }
    tupClient = BaseTarsHttp(
      "http://wup.huya.com",
      "liveui",
      headers: requestHeaders,
    );
    messageBoardClient = BaseTarsHttp(
      "http://wup.huya.com",
      "wupui",
      headers: requestHeaders,
    );
  }

  @override
  String id = "huya";

  @override
  String name = "虎牙直播";
  static List<LiveCategory>? _cachedCategories;
  static DateTime? _cachedCategoriesAt;

  @override
  LiveDanmaku getDanmaku() => HuyaDanmaku();

  String? _resolveHuyaCategoryId(Map<dynamic, dynamic> liveInfo) {
    final gid = int.tryParse(liveInfo["iGid"]?.toString() ?? "");
    if (gid != null && gid > 0) {
      return gid.toString();
    }
    final gameId = int.tryParse(liveInfo["iGameId"]?.toString() ?? "");
    if (gameId != null && gameId > 0) {
      return gameId.toString();
    }
    return null;
  }

  String? _resolveHuyaCategoryPic(String? categoryId) {
    if (categoryId == null || categoryId.isEmpty) {
      return null;
    }
    return "https://huyaimg.msstatic.com/cdnimage/game/$categoryId-MS.jpg";
  }

  String? _resolveHuyaParentCategoryId(Map<dynamic, dynamic> liveInfo) {
    final bussType = int.tryParse(liveInfo["iBussType"]?.toString() ?? "");
    if (bussType == null || bussType <= 0) {
      return null;
    }
    return bussType.toString();
  }

  String? _resolveHuyaParentCategoryName(Map<dynamic, dynamic> liveInfo) {
    final bussType = int.tryParse(liveInfo["iBussType"]?.toString() ?? "");
    if (bussType == null) {
      return null;
    }
    return _bussTypeNames[bussType];
  }

  @override
  Future<List<LiveCategory>> getCategores() async {
    final cached = _cachedCategories;
    final cachedAt = _cachedCategoriesAt;
    if (cached != null &&
        cachedAt != null &&
        DateTime.now().difference(cachedAt) < const Duration(minutes: 15)) {
      return cached
          .map(
            (item) => LiveCategory(
              id: item.id,
              name: item.name,
              children: List<LiveSubCategory>.from(item.children),
            ),
          )
          .toList();
    }
    List<LiveCategory> categories = [
      LiveCategory(id: "1", name: "网游", children: []),
      LiveCategory(id: "2", name: "单机", children: []),
      LiveCategory(id: "8", name: "娱乐", children: []),
      LiveCategory(id: "3", name: "手游", children: []),
    ];

    final subCategories =
        await Future.wait(categories.map((item) => getSubCategores(item.id)));
    for (var i = 0; i < categories.length; i += 1) {
      var item = categories[i];
      var items = subCategories[i];
      item.children.addAll(items);
    }
    _cachedCategories = categories
        .map(
          (item) => LiveCategory(
            id: item.id,
            name: item.name,
            children: List<LiveSubCategory>.from(item.children),
          ),
        )
        .toList();
    _cachedCategoriesAt = DateTime.now();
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
    // if (urlData.lines.isEmpty) {
    //   urlData.lines = [
    //     HuyaLineModel(line: "tx.flv.huya.com", lineType: HuyaLineType.flv,),
    //     HuyaLineModel(line: "bd.flv.huya.com", lineType: HuyaLineType.flv),
    //     HuyaLineModel(line: "al.flv.huya.com", lineType: HuyaLineType.flv),
    //     HuyaLineModel(line: "hw.flv.huya.com", lineType: HuyaLineType.flv),
    //   ];
    // }
    //var url = getRealUrl(urlData.url);

    for (var item in urlData.bitRates) {
      // var urls = <String>[];
      // for (var line in urlData.lines) {
      //   var src = line.line;
      //   src += "/${line.streamName}";
      //   if (line.lineType == HuyaLineType.flv) {
      //     //src = src.replaceAll(".m3u8", ".flv");
      //     src += ".flv";
      //   }
      //   if (line.lineType == HuyaLineType.hls) {
      //     src += ".m3u8";
      //   }
      //   var parms = processAnticode(
      //     line.lineType == HuyaLineType.flv
      //         ? line.flvAntiCode
      //         : line.hlsAntiCode,
      //     urlData.uid,
      //     line.streamName,
      //   );
      //   src += "?$parms";
      //   if (item.bitRate > 0) {
      //     src += "&ratio=${item.bitRate}";
      //   }
      //   urls.add(src);
      // }

      qualities.add(
        LivePlayQuality(
          data: {
            "urls": urlData.lines,
            "bitRate": item.bitRate,
            "codec": resolveCodecForQuality(item.name),
          },
          quality: item.name,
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
    final codec = quality.data is Map && quality.data["codec"] is int
        ? quality.data["codec"] as int
        : 264;
    for (var element in quality.data["urls"]) {
      var line = element as HuyaLineModel;
      var url = await getPlayUrl(line, quality.data["bitRate"], codec: codec);
      ls.add(url);
    }
    // 最新UA需要额外验证，此方法暂时弃用
    // var ua = await getHuYaUA();
    return LivePlayUrl(
      urls: ls,
      headers: {
        "user-agent": HYSDK_UA,
        if (customCookie.isNotEmpty) "cookie": customCookie,
      },
    );
  }

  /// 按清晰度名选择编解码：登录态下 HDR/蓝光/原画挡位走 h265，
  /// 其余保持 h264（未登录一律 264）
  int resolveCodecForQuality(String name) {
    if (customCookie.isEmpty) {
      return 264;
    }
    const premiumMarks = ['HDR', '蓝光', '原画'];
    return premiumMarks.any(name.contains) ? 265 : 264;
  }

  Future<String> getPlayUrl(HuyaLineModel line, int bitRate,
      {int codec = 264}) async {
    var antiCode = await getCndTokenInfoEx(line.streamName);
    antiCode = buildAntiCode(line.streamName, line.presenterUid, antiCode);
    var url = '${line.line}/${line.streamName}.flv?${antiCode}&codec=$codec';
    if (bitRate > 0) {
      url += "&ratio=$bitRate";
    }
    return url;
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
    var platformId = int.tryParse(mapAnti["t"]?.first ?? "0");

    bool isWap = platformId == 103;
    var clacStartTime = DateTime.now().millisecondsSinceEpoch;

    CoreLog.i(
      "using $presenterUid | ctype-{$ctype} | platformId - {$platformId} | isWap - {$isWap} | $clacStartTime",
    );

    var seqId = presenterUid + clacStartTime;
    final secretHash = md5
        .convert(utf8.encode('$seqId|$ctype|$platformId'))
        .toString();

    final convertUid = rotl64(presenterUid);
    final calcUid = isWap ? presenterUid : convertUid;
    final fm = Uri.decodeComponent(mapAnti['fm']!.first);
    final secretPrefix = utf8.decode(base64.decode(fm)).split('_').first;
    var wsTime = mapAnti['wsTime']!.first;
    final secretStr =
        '${secretPrefix}_${calcUid}_${stream}_${secretHash}_$wsTime';

    final wsSecret = md5.convert(utf8.encode(secretStr)).toString();

    final rnd = Random();
    final ct = ((int.parse(wsTime, radix: 16) + rnd.nextDouble()) * 1000)
        .toInt();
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
  Future<LiveRoomDetail> getRoomDetail({required String roomId}) async {
    var roomInfo = await _getRoomInfo(roomId);
    var tLiveInfo = roomInfo["roomInfo"]?["tLiveInfo"];
    var tProfileInfo = roomInfo["roomInfo"]?["tProfileInfo"];
    if (tLiveInfo is! Map || tProfileInfo is! Map) {
      // 关键字段缺失：多半是虎牙调整了移动端页面数据结构（参考 SlotSun #189
      // 的 gameStreamInfoList 挪位事故），给语义化错误而非裸异常
      throw CoreError("虎牙房间数据结构变更，请联系开发者适配");
    }
    var topSid = _asPositiveInt(roomInfo["topSid"]);
    var subSid = _asPositiveInt(roomInfo["subSid"]);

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
            flvAntiCode: item["sFlvAntiCode"].toString(),
            hlsAntiCode: item["sHlsAntiCode"].toString(),
            streamName: item["sStreamName"].toString(),
            cdnType: item["sCdnType"].toString(),
            presenterUid: topSid > 0 ? topSid : subSid,
          ),
        );
      }
    }

    //清晰度
    var biterates = tLiveInfo["tLiveStreamInfo"]["vBitRateInfo"]["value"];
    for (var item in biterates) {
      var name = item["sDisplayName"].toString();
      // HDR 挡位需要登录态才能拉到可用流：未配置 Cookie 时隐藏，
      // 配置后保留展示（赛事最高清晰度常带 HDR 标记）
      if (name.contains("HDR") && customCookie.isEmpty) {
        continue;
      }
      huyaBiterates.add(
        HuyaBitRateModel(bitRate: item["iBitRate"], name: name),
      );
    }

    final categoryId = _resolveHuyaCategoryId(tLiveInfo);
    final categoryName = tLiveInfo["sGameFullName"]?.toString().trim();
    final categoryParentId = _resolveHuyaParentCategoryId(tLiveInfo);
    final categoryParentName = _resolveHuyaParentCategoryName(tLiveInfo);

    return LiveRoomDetail(
      cover: tLiveInfo["sScreenshot"].toString(),
      online: tLiveInfo["lTotalCount"],
      roomId: tLiveInfo["lProfileRoom"].toString(),
      title: title,
      userName: tProfileInfo["sNick"].toString(),
      userAvatar: tProfileInfo["sAvatar180"].toString(),
      introduction: tLiveInfo["sIntroduction"].toString(),
      notice: roomInfo["welcomeText"].toString(),
      status: roomInfo["roomInfo"]["eLiveStatus"] == 2,
      data: HuyaUrlDataModel(
        url:
            "https:${utf8.decode(base64.decode(roomInfo["roomProfile"]["liveLineUrl"].toString()))}",
        lines: huyaLines,
        bitRates: huyaBiterates,
        uid: getUid(t: 13, e: 10),
      ),
      danmakuData: HuyaDanmakuArgs(
        ayyuid: tLiveInfo["lYyid"] ?? 0,
        topSid: topSid,
        subSid: subSid,
      ),
      url: "https://www.huya.com/$roomId",
      categoryId: categoryId,
      categoryName: categoryName?.isEmpty ?? true ? null : categoryName,
      categoryParentId: categoryParentId,
      categoryParentName: categoryParentName,
      categoryPic: _resolveHuyaCategoryPic(categoryId),
    );
  }

  Future<Map> _getRoomInfo(String roomId) async {
    var resultText = await HttpClient.instance.getText(
      "https://m.huya.com/$roomId",
      queryParameters: {},
      header: {"user-agent": kUserAgent},
    );
    var text = RegExp(
      r"window\.HNF_GLOBAL_INIT.=.\{[\s\S]*?\}[\s\S]*?</script>",
      multiLine: false,
    ).firstMatch(resultText)?.group(0);
    if (text == null) {
      // 页面结构变更（HNF_GLOBAL_INIT 缺失）时给出可定位的语义错误，
      // 而不是空指针异常，方便第一时间发现"平台改版"
      throw CoreError("虎牙页面数据结构变更或访问受限，请稍后重试");
    }
    var jsonText = text
        .replaceAll(RegExp(r"window\.HNF_GLOBAL_INIT.=."), '')
        .replaceAll("</script>", "")
        .replaceAllMapped(RegExp(r'function.*?\(.*?\).\{[\s\S]*?\}'), (match) {
          return '""';
        });

    var jsonObj = json.decode(jsonText);
    var topSid = int.tryParse(
      RegExp(r'lChannelId":([0-9]+)').firstMatch(resultText)?.group(1) ?? "0",
    );
    var subSid = int.tryParse(
      RegExp(r'lSubChannelId":([0-9]+)').firstMatch(resultText)?.group(1) ??
          "0",
    );
    topSid = topSid != null && topSid > 0
        ? topSid
        : _firstPositiveIntByKeys(jsonObj, const {"lchannelid", "channelid"});
    subSid = subSid != null && subSid > 0
        ? subSid
        : _firstPositiveIntByKeys(jsonObj, const {
            "lsubchannelid",
            "subchannelid",
          });
    jsonObj["topSid"] = topSid;
    jsonObj["subSid"] = subSid;
    return jsonObj;
  }

  int _asPositiveInt(dynamic value) {
    if (value is int) {
      return value > 0 ? value : 0;
    }
    final parsed = int.tryParse(value?.toString().trim() ?? "");
    return parsed != null && parsed > 0 ? parsed : 0;
  }

  int _firstPositiveIntByKeys(
    dynamic source,
    Set<String> keys, {
    int depth = 0,
  }) {
    if (source == null || depth > 8) {
      return 0;
    }
    if (source is Map) {
      for (final entry in source.entries) {
        final key = entry.key?.toString().toLowerCase();
        if (key != null && keys.contains(key)) {
          final value = _asPositiveInt(entry.value);
          if (value > 0) {
            return value;
          }
        }
      }
      for (final value in source.values) {
        final result = _firstPositiveIntByKeys(value, keys, depth: depth + 1);
        if (result > 0) {
          return result;
        }
      }
    } else if (source is List) {
      for (final item in source) {
        final result = _firstPositiveIntByKeys(item, keys, depth: depth + 1);
        if (result > 0) {
          return result;
        }
      }
    }
    return 0;
  }

  /// 搜索接口的 start 并非偏移量：start>0 时返回的是"前 start+rows 条"的累积结果，
  /// 且累计窗口上限只有 40 条。因此固定 start=0，通过 rows 扩大累积窗口，
  /// 再截取 (page-1)*20 ~ page*20 区间作为当前页。
  @override
  Future<LiveSearchRoomResult> searchRooms(
    String keyword, {
    int page = 1,
  }) async {
    const pageSize = 20;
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
        "rows": page * pageSize,
        "start": 0,
      },
    );
    var result = json.decode(resultText);
    var docs = result["response"]["3"]["docs"] as List? ?? const [];
    // rows 超过服务端上限时 docs 可能不足 page*20 条，skip 不会越界
    var pageDocs = docs.skip((page - 1) * pageSize);
    var items = <LiveRoomItem>[];
    for (var item in pageDocs) {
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
    var hasMore =
        (result["response"]["3"]["numFound"] as int? ?? 0) > (page * pageSize);
    return LiveSearchRoomResult(hasMore: hasMore, items: items);
  }

  @override
  Future<LiveSearchAnchorResult> searchAnchors(
    String keyword, {
    int page = 1,
  }) async {
    const pageSize = 20;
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
        "rows": page * pageSize,
        "start": 0,
      },
    );
    var result = json.decode(resultText);
    var docs = result["response"]["1"]["docs"] as List? ?? const [];
    var pageDocs = docs.skip((page - 1) * pageSize);
    var items = <LiveAnchorItem>[];
    for (var item in pageDocs) {
      var anchorItem = LiveAnchorItem(
        roomId: item["room_id"].toString(),
        avatar: item["game_avatarUrl180"].toString(),
        userName: item["game_nick"].toString(),
        liveStatus: item["gameLiveOn"],
      );
      items.add(anchorItem);
    }
    var hasMore =
        (result["response"]["1"]["numFound"] as int? ?? 0) > (page * pageSize);
    return LiveSearchAnchorResult(hasMore: hasMore, items: items);
  }

  @override
  Future<bool> getLiveStatus({required String roomId}) async {
    var roomInfo = await _getRoomInfo(roomId);
    return roomInfo["roomInfo"]["eLiveStatus"] == 2;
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
    final rotatedLow = ((low << 8) | (low >> 24)) & 0xFFFFFFFF;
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
    final seqId = (DateTime.now().millisecondsSinceEpoch + int.parse(uid))
        .toString();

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
    LiveRoomDetail? detail,
  }) async {
    //尚不支持
    final pidCandidates = <int>{};
    final danmakuArgs = detail?.danmakuData is HuyaDanmakuArgs
        ? detail!.danmakuData as HuyaDanmakuArgs
        : null;
    if (danmakuArgs != null) {
      if (danmakuArgs.topSid > 0) {
        pidCandidates.add(danmakuArgs.topSid);
      }
      if (danmakuArgs.subSid > 0) {
        pidCandidates.add(danmakuArgs.subSid);
      }
    }
    if (detail?.data is HuyaUrlDataModel) {
      final data = detail!.data as HuyaUrlDataModel;
      for (final line in data.lines) {
        if (line.presenterUid > 0) {
          pidCandidates.add(line.presenterUid);
        }
      }
    }

    final profileRoomId = int.tryParse(roomId) ?? 0;
    if (profileRoomId > 0) {
      pidCandidates.add(profileRoomId);
    }

    if (pidCandidates.isEmpty ||
        (pidCandidates.length == 1 && pidCandidates.contains(profileRoomId))) {
      final roomInfo = await _getRoomInfo(roomId);
      final topSid = roomInfo["topSid"];
      final subSid = roomInfo["subSid"];
      if (topSid is int && topSid > 0) {
        pidCandidates.add(topSid);
      }
      if (subSid is int && subSid > 0) {
        pidCandidates.add(subSid);
      }
    }

    if (pidCandidates.isEmpty) {
      _logHeadlineEmpty(roomId, pidCandidates, "no pid candidate");
      return [];
    }

    for (final pid in pidCandidates) {
      if (pid <= 0) {
        continue;
      }
      try {
        final messages = await _fetchHeadLineMessages(pid);
        if (messages.isNotEmpty) {
          return messages;
        }
      } catch (e) {
        CoreLog.error("Huya headline fetch failed for pid=$pid: $e");
      }
    }
    _logHeadlineEmpty(roomId, pidCandidates, "empty response");
    return [];
  }

  void _logHeadlineEmpty(String roomId, Set<int> pidCandidates, String reason) {
    final now = DateTime.now();
    final last = _lastHeadlineEmptyLogAt;
    if (last != null && now.difference(last) < const Duration(minutes: 1)) {
      return;
    }
    _lastHeadlineEmptyLogAt = now;
    CoreLog.d(
      "Huya headline $reason, roomId=$roomId, pidCandidates=${pidCandidates.join(",")}",
    );
  }

  @override
  Future<List<LiveContributionRankItem>> getContributionRank({
    required String roomId,
    LiveRoomDetail? detail,
  }) {
    return Future.value(<LiveContributionRankItem>[]);
  }

  Future<List<LiveSuperChatMessage>> _fetchHeadLineMessages(int pid) async {
    final userId = HuyaUserId()..sHuYaUA = HYSDK_UA;
    final req = GetGameEventMessageBoardReq()
      ..lPid = pid
      ..tId = userId
      ..iMessageBoardScope = 0
      ..iPageSize = 10;
    final rsp = await messageBoardClient.tupRequest(
      "getHeadLineMessageBoard",
      req,
      GetGameEventMessageBoardRsp(),
    );

    final now = DateTime.now();
    return rsp.tMessageBoardPanel.vGameEventMessageBoardInfo
        .map((item) {
          final content = item.sContent.trim();
          if (content.isEmpty) {
            return null;
          }

          final remainingSeconds = item.iCountDown > 0
              ? item.iCountDown
              : item.iTotalSec;
          if (remainingSeconds <= 0) {
            return null;
          }

          final totalSeconds = item.iTotalSec > 0
              ? item.iTotalSec
              : remainingSeconds;
          final price = item.iCost > 0
              ? item.iCost
              : item.iCostPay > 0
              ? max(1, (item.iCostPay / 100).round())
              : 0;
          final endTime = now.add(Duration(seconds: max(1, remainingSeconds)));
          final startTime = endTime.subtract(
            Duration(seconds: max(1, totalSeconds)),
          );
          return LiveSuperChatMessage(
            id: item.lMessageId > 0 ? item.lMessageId.toString() : null,
            backgroundBottomColor: "#F97316",
            backgroundColor: "#FED7AA",
            endTime: endTime,
            face: item.tMessageUser.sAvatar,
            message: content,
            price: price,
            startTime: startTime,
            userName: item.tMessageUser.sNick.trim(),
          );
        })
        .whereType<LiveSuperChatMessage>()
        .toList();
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

  HuyaBitRateModel({required this.bitRate, required this.name});

  @override
  String toString() {
    return json.encode({"name": name, "bitRate": bitRate});
  }
}
