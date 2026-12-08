import 'common/request_pool.dart';
import 'dart:async';
import 'dart:convert';
import 'model/room_category_name.dart';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:simple_live_core/simple_live_core.dart';
import 'package:simple_live_core/src/common/convert_helper.dart';
import 'package:simple_live_core/src/common/core_error.dart';
import 'package:simple_live_core/src/common/http_client.dart';
import 'package:simple_live_core/src/scripts/douyin_sign.dart';

class DouyinDetailTrace {
  final String roomId;
  final String source;
  final int? apiMs;
  final int? htmlMs;
  final int signMs;
  final bool usedFallback;
  final String? error;

  const DouyinDetailTrace({
    required this.roomId,
    required this.source,
    this.apiMs,
    this.htmlMs,
    this.signMs = 0,
    this.usedFallback = false,
    this.error,
  });
}

class DouyinSite implements LiveSite {
  DouyinSite({this.strictQuality = false});

  final bool strictQuality;

  Duration apiDetailBudget = const Duration(seconds: 6);
  Duration htmlHedgeDelay = const Duration(milliseconds: 1800);
  Duration htmlChallengeCooldown = const Duration(minutes: 2);
  Duration htmlDetailBudget = const Duration(seconds: 4);
  Duration htmlConnectTimeout = const Duration(seconds: 2);
  Duration htmlReceiveTimeout = const Duration(seconds: 2);
  int htmlMaxBytes = 1536 * 1024;
  DateTime Function() clock = DateTime.now;
  DateTime? _htmlChallengeCooldownUntil;

  bool get _isHtmlChallengeActive {
    final until = _htmlChallengeCooldownUntil;
    return until != null && clock().isBefore(until);
  }

  final Map<String, DouyinDetailTrace> _lastDetailTraces =
      <String, DouyinDetailTrace>{};

  void _recordDetailTrace(DouyinDetailTrace trace) {
    _lastDetailTraces.remove(trace.roomId);
    if (_lastDetailTraces.length >= 8) {
      _lastDetailTraces.remove(_lastDetailTraces.keys.first);
    }
    _lastDetailTraces[trace.roomId] = trace;
  }

  /// 读取并移除最近一次抖音详情加载分段耗时记录，用于启动诊断链路汇聚。
  DouyinDetailTrace? takeLastDetailTrace(String roomId) =>
      _lastDetailTraces.remove(roomId);

  @override
  String id = "douyin";

  @override
  String name = "抖音直播";

  @override
  LiveDanmaku getDanmaku() => DouyinDanmaku();

  @override
  Future<dynamic> resolveDanmakuData(LiveRoomDetail detail) async =>
      detail.danmakuData;

  /// 使用 QQBrowser User-Agent（参考 DouyinLiveRecorder）
  static const String kDefaultUserAgent =
      "Mozilla/5.0 (Windows NT 10.0; WOW64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/116.0.5845.97 Safari/537.36 Core/1.116.567.400 QQBrowser/19.7.6764.400";

  static const String kDefaultReferer = "https://live.douyin.com";

  static const String kDefaultAuthority = "live.douyin.com";

  /// 默认 Cookie - 只需要 ttwid 字段即可获取所有画质（包括蓝光）
  /// 经过测试验证，LOGIN_STATUS=1 等其他字段都是可选的
  static const String kDefaultCookie =
      "ttwid=1%7CB1qls3GdnZhUov9o2NxOMxxYS2ff6OSvEWbv0ytbES4%7C1680522049%7C280d802d6d478e3e78d0c807f7c487e7ffec0ae4e5fdd6a0fe74c3c6af149511";

  /// 用户设置的 cookie
  String _cookie = "";
  String? _visitorCookie;
  Future<String>? _visitorCookieRequest;
  Map<String, dynamic>? _recommendHeaders;
  final Map<String, String> _webPartitionNames = {};
  Future<List<LiveCategory>>? _followCategoryRequest;

  String get cookie => _cookie;
  set cookie(String value) {
    if (_cookie == value) return;
    _cookie = value;
    _visitorCookie = null;
    _recommendHeaders = null;
  }

  void _logDebug(String msg) {
    CoreLog.d("[Douyin] $msg");
  }

  Map<String, dynamic> headers = {
    "Authority": kDefaultAuthority,
    "Referer": kDefaultReferer,
    "User-Agent": kDefaultUserAgent,
  };

  Future<Map<String, dynamic>> getRequestHeaders() async {
    final configured = cookie.isNotEmpty ? cookie : kDefaultCookie;
    return {
      ...headers,
      'cookie': _visitorCookie == null
          ? configured
          : _mergeCookies(configured, [_visitorCookie!]),
    };
  }

  String _mergeCookies(String original, Iterable<String> updates) {
    final values = <String, String>{};
    for (final value in [...original.split(';'), ...updates]) {
      final entry = value.split(';').first.trim();
      final separator = entry.indexOf('=');
      if (separator > 0) values[entry.substring(0, separator)] = entry;
    }
    return values.values.join('; ');
  }

  Future<String> _fetchVisitorCookie() async {
    // 首页 HEAD 即使返回 404，也可能在响应头中发放访客会话。
    final response = await HttpClient.instance.head(
      'https://live.douyin.com/',
      header: {...headers},
      receiveTimeout: const Duration(milliseconds: 1500),
      sendTimeout: const Duration(milliseconds: 1500),
      allowRetry: false,
    );
    final value = (response.headers['set-cookie'] ?? []).firstWhere(
      (value) => value.trimLeft().startsWith('ttwid='),
      orElse: () => '',
    );
    if (value.isEmpty) throw const FormatException('抖音未返回访客会话');
    return value.split(';').first.trim();
  }

  Future<void> _refreshVisitorCookie() async {
    final configured = cookie;
    final pending = _visitorCookieRequest ??= _fetchVisitorCookie();
    try {
      final value = await pending;
      // 并发更新关注时共享请求，不覆盖请求期间修改的账号配置。
      if (cookie == configured) _visitorCookie = value;
    } finally {
      if (identical(_visitorCookieRequest, pending)) {
        _visitorCookieRequest = null;
      }
    }
  }

  @override
  void prefetchRoom(String roomId) {
    unawaited(DouyinSign.warmUp());
  }

  /// 预热抖音访客会话 Cookie（ttwid）与后台签名 Isolate，避免首次进房现抓现编译。
  Future<void> warmup() async {
    unawaited(DouyinSign.warmUp());
    if (cookie.isNotEmpty || _visitorCookie != null) return;
    try {
      await _refreshVisitorCookie().timeout(const Duration(seconds: 2));
    } catch (_) {}
  }

  @override
  Future<List<LiveCategory>> getCategores() async {
    var result = await HttpClient.instance.getText(
      "https://live.douyin.com/",
      queryParameters: {},
      header: await getRequestHeaders(),
    );
    void collect(dynamic node) {
      if (node is! Map) return;
      final partition = node['partition'];
      final id = partition is Map ? douyinWebPartitionId(partition) : null;
      final title = partition is Map
          ? firstCategoryName([partition['title']])
          : null;
      if (id != null && title != null) _webPartitionNames[id] = title;
      final children = node['sub_partition'];
      if (children is List) {
        for (final child in children) {
          collect(child);
        }
      }
    }

    for (final node in _parseCategoryData(result)) {
      collect(node);
    }
    return parseCategories(result);
  }

  /// 只供关注页使用官方网页分区；不再次获取直播间详情。
  Future<String?> getFollowCategoryName(LiveRoomDetail detail) async {
    if (detail.leafCategoryName != null && detail.leafCategoryName != '游戏') {
      return detail.leafCategoryName;
    }
    final fallback = detail.webParentCategoryName ?? '其他';
    final id = detail.categoryId;
    if (id == null) return fallback;
    if (_webPartitionNames.isEmpty) {
      final request = _followCategoryRequest ??= getCategores();
      try {
        await request;
      } catch (error) {
        // 分类目录失败仅影响分类回退，不改变直播状态或播放结果。
        CoreLog.error(error);
      } finally {
        // 失败或空目录不能永久缓存；仅在缺少叶子分类时允许下次补齐。
        if (_webPartitionNames.isEmpty &&
            identical(_followCategoryRequest, request)) {
          _followCategoryRequest = null;
        }
      }
    }
    final name = _webPartitionNames[id];
    return name == null || name == '游戏' ? fallback : name;
  }

  static List<dynamic> _parseCategoryData(String page) {
    const marker = r'\"categoryData\":';
    final markerIndex = page.indexOf(marker);
    if (markerIndex < 0) throw const FormatException('未找到抖音分类数据');
    final start = page.indexOf('[', markerIndex + marker.length);
    if (start < 0) throw const FormatException('抖音分类数据格式错误');
    var depth = 0;
    var end = -1;
    for (var i = start; i < page.length; i++) {
      if (page[i] == '[') depth++;
      if (page[i] == ']' && --depth == 0) {
        end = i;
        break;
      }
    }
    if (end < 0) throw const FormatException('抖音分类数据不完整');
    final encoded = page.substring(start, end + 1);
    return json.decode(json.decode('"$encoded"') as String) as List<dynamic>;
  }

  static List<LiveCategory> parseCategories(String page) {
    final renderDataJson = _parseCategoryData(page);
    List<LiveCategory> categories = [];

    for (var item in renderDataJson) {
      List<LiveSubCategory> subs = [];
      var id = '${item["partition"]["id_str"]},${item["partition"]["type"]}';
      for (var subItem in item["sub_partition"]) {
        var subCategory = LiveSubCategory(
          id: '${subItem["partition"]["id_str"]},${subItem["partition"]["type"]}',
          name: asT<String?>(subItem["partition"]["title"]) ?? "",
          parentId: id,
          pic: "",
        );
        subs.add(subCategory);
      }

      var category = LiveCategory(
        children: subs,
        id: id,
        name: asT<String?>(item["partition"]["title"]) ?? "",
      );
      subs.insert(
        0,
        LiveSubCategory(
          id: category.id,
          name: category.name,
          parentId: category.id,
          pic: "",
        ),
      );
      categories.add(category);
    }
    return categories;
  }

  @override
  Future<LiveCategoryResult> getCategoryRooms(
    LiveSubCategory category, {
    int page = 1,
  }) async {
    var ids = category.id.split(',');
    var partitionId = ids[0];
    var partitionType = ids[1];

    String serverUrl =
        "https://live.douyin.com/webcast/web/partition/detail/room/v2/";
    var uri = Uri.parse(serverUrl).replace(
      scheme: "https",
      port: 443,
      queryParameters: {
        "aid": '6383',
        "app_name": "douyin_web",
        "live_id": '1',
        "device_platform": "web",
        "language": "zh-CN",
        "enter_from": "link_share",
        "cookie_enabled": "true",
        "screen_width": "1980",
        "screen_height": "1080",
        "browser_language": "zh-CN",
        "browser_platform": "Win32",
        "browser_name": "Edge",
        "browser_version": "125.0.0.0",
        "browser_online": "true",
        "count": '15',
        "offset": ((page - 1) * 15).toString(),
        "partition": partitionId,
        "partition_type": partitionType,
        "req_from": '2',
      },
    );
    var requestUrl = await DouyinSign.getAbogusUrlAsync(
      uri.toString(),
      kDefaultUserAgent,
    );

    var result = await HttpClient.instance.getJson(
      requestUrl,
      header: await getRequestHeaders(),
    );

    var hasMore = (result["data"]["data"] as List).length >= 15;
    var items = <LiveRoomItem>[];
    for (var item in result["data"]["data"]) {
      var roomItem = LiveRoomItem(
        roomId: item["web_rid"],
        title: item["room"]["title"].toString(),
        cover: item["room"]["cover"]["url_list"][0].toString(),
        userName: item["room"]["owner"]["nickname"].toString(),
        online:
            int.tryParse(
              item["room"]["room_view_stats"]["display_value"].toString(),
            ) ??
            0,
      );
      items.add(roomItem);
    }
    return LiveCategoryResult(hasMore: hasMore, items: items);
  }

  @override
  Future<LiveCategoryResult> getRecommendRooms({int page = 1}) async {
    // Room validation may renew the visitor cookie. Changing that cookie
    // between recommendation pages resets the upstream feed to its first batch,
    // even with a nonzero offset. Pin this feed's session until refresh/account
    // change; room validation can still renew its own session independently.
    if (page == 1 || _recommendHeaders == null) {
      _recommendHeaders = await getRequestHeaders();
    }
    final recommendHeaders = _recommendHeaders!;
    String serverUrl =
        "https://live.douyin.com/webcast/web/partition/detail/room/v2/";
    var uri = Uri.parse(serverUrl).replace(
      scheme: "https",
      port: 443,
      queryParameters: {
        "aid": '6383',
        "app_name": "douyin_web",
        "live_id": '1',
        "device_platform": "web",
        "language": "zh-CN",
        "enter_from": "link_share",
        "cookie_enabled": "true",
        "screen_width": "1980",
        "screen_height": "1080",
        "browser_language": "zh-CN",
        "browser_platform": "Win32",
        "browser_name": "Edge",
        "browser_version": "125.0.0.0",
        "browser_online": "true",
        "count": '15',
        "offset": ((page - 1) * 15).toString(),
        "partition": '720',
        "partition_type": '1',
        "req_from": '2',
        // Sign the cache-buster too; a refresh must reach the upstream server.
        "_": DateTime.now().microsecondsSinceEpoch.toString(),
      },
    );
    var requestUrl = await DouyinSign.getAbogusUrlAsync(
      uri.toString(),
      kDefaultUserAgent,
    );

    var result = await HttpClient.instance.getJson(
      requestUrl,
      header: {
        ...recommendHeaders,
        'Cache-Control': 'no-cache',
        'Pragma': 'no-cache',
      },
    );

    final data = result is Map ? result['data'] : null;
    final rows = data is Map ? data['data'] : null;
    if (result is! Map || result['status_code'] != 0 || rows is! List) {
      throw CoreError('抖音推荐接口未返回有效数据，请稍后刷新');
    }
    final ids = <String>{};
    for (final row in rows) {
      if (row is! Map) continue;
      final id = row['web_rid']?.toString() ?? '';
      if (id.isNotEmpty && id != '0') ids.add(id);
    }
    // This feed returns status=0 even for live rooms. It is NOT a live-state
    // signal. Revalidate against room detail rather than displaying stale cards
    // or dropping the entire feed. O(n) requests, at most four in flight.
    final roomIds = ids.toList();
    final verified = List<LiveRoomItem?>.filled(roomIds.length, null);
    var next = 0;
    var failures = 0;
    Future<void> worker() async {
      while (next < roomIds.length) {
        final index = next++;
        try {
          final room = await getRoomDetail(roomId: roomIds[index]);
          if (room.status) {
            verified[index] = LiveRoomItem(
              roomId: room.roomId,
              title: room.title,
              cover: room.cover,
              userName: room.userName,
              online: room.online,
            );
          }
        } catch (error) {
          failures++;
          CoreLog.w('抖音推荐房间状态校验失败: ${roomIds[index]} $error');
        }
      }
    }

    await Future.wait(List.generate(min(4, roomIds.length), (_) => worker()));
    final items = verified.whereType<LiveRoomItem>().toList();
    if (items.isEmpty && failures > 0) {
      throw CoreError('抖音推荐直播状态校验失败，请稍后刷新');
    }
    // A short recommendation batch or an all-offline filtered batch does not
    // mean the feed is exhausted. Prefer an explicit flag when available.
    final more = data['has_more'];
    final hasMore = more == null
        ? rows.isNotEmpty
        : more == true || more == 1 || more == '1';
    return LiveCategoryResult(hasMore: hasMore, items: items);
  }

  @override
  Future<LiveRoomDetail> getRoomDetail({required String roomId}) =>
      _roomRequests.run(jsonEncode([cookie, roomId]), () => _loadRoomDetail(roomId));

  final _roomRequests = InFlightRequests<LiveRoomDetail>();

  @override
  Future<LiveRoomDetail> refreshRoomDetail({required String roomId}) {
    _roomRequests.invalidate(jsonEncode([cookie, roomId]));
    return getRoomDetail(roomId: roomId);
  }

  Future<LiveRoomDetail> _loadRoomDetail(String roomId) {
    // 有两种roomId，一种是webRid，一种是roomId
    // roomId是一次性的，用户每次重新开播都会生成一个新的roomId
    // roomId一般长度为19位，例如：7376429659866598196
    // webRid是固定的，用户每次开播都是同一个webRid
    // webRid一般长度为11-12位，例如：416144012050
    // 这里简单进行判断，如果roomId长度小于等于16，则认为是webRid
    return roomId.length <= 16
        ? getRoomDetailByWebRid(roomId)
        : getRoomDetailByRoomId(roomId);
  }

  /// 通过roomId获取直播间信息
  /// - [roomId] 直播间ID
  /// - 返回直播间信息
  Future<LiveRoomDetail> getRoomDetailByRoomId(String roomId) async {
    // 读取房间信息
    final apiWatch = Stopwatch()..start();
    var roomData = await _getRoomDataByRoomId(roomId);
    apiWatch.stop();

    // 通过房间信息获取WebRid
    var webRid = roomData["data"]["room"]["owner"]["web_rid"].toString();

    // 读取用户唯一ID，用于弹幕连接
    // 似乎这个参数不是必须的，先随机生成一个
    //var userUniqueId = await _getUserUniqueId(webRid);
    var userUniqueId = generateRandomNumber(12).toString();

    var room = roomData["data"]["room"];
    final webPartition = douyinWebPartition(room, roomData['data']);
    var owner = room["owner"];

    final status = int.tryParse(room['status']?.toString() ?? '');
    if (status == null) throw StateError('抖音房间未返回直播状态');

    // roomId是一次性的，用户每次重新开播都会生成一个新的roomId
    // 所以如果roomId对应的直播间状态不是直播中，就通过webRid获取直播间信息
    if (status == 4) {
      var result = await getRoomDetailByWebRid(webRid);
      return result;
    }

    var roomStatus = status == 2;
    // 主要是为了获取cookie,用于弹幕websocket连接
    var headers = await getRequestHeaders();
    _recordDetailTrace(
      DouyinDetailTrace(
        roomId: roomId,
        source: 'api',
        apiMs: apiWatch.elapsedMilliseconds,
        usedFallback: false,
      ),
    );

    return LiveRoomDetail(
      roomId: webRid,
      categoryName: douyinCategoryName(room),
      categoryId: douyinWebPartitionId(webPartition),
      leafCategoryName: firstCategoryName([webPartition?['title']]),
      webParentCategoryName: douyinWebParentCategoryName(
        room,
        roomData['data'],
      ),
      title: room["title"].toString(),
      cover: roomStatus ? room["cover"]["url_list"][0].toString() : "",
      userName: owner["nickname"].toString(),
      userAvatar: owner["avatar_thumb"]["url_list"][0].toString(),
      online: roomStatus
          ? asT<int?>(room["room_view_stats"]["display_value"]) ?? 0
          : 0,
      status: roomStatus,
      url: "https://live.douyin.com/$webRid",
      introduction: owner["signature"].toString(),
      notice: "",
      danmakuData: DouyinDanmakuArgs(
        webRid: webRid,
        roomId: roomId,
        userId: userUniqueId,
        cookie: headers["cookie"],
      ),
      data: _normalizeStreamUrl(room["stream_url"]),
    );
  }

  /// Start the page fallback on a slow or failed API call, under its own budget.
  Future<LiveRoomDetail> getRoomDetailByWebRid(String webRid) async {
    var signMs = 0;
    final apiWatch = Stopwatch()..start();
    final htmlWatch = Stopwatch();
    final apiCancel = CancelToken();
    final htmlCancel = CancelToken();
    final result = Completer<LiveRoomDetail>();
    final startHtml = Completer<void>();
    Object? apiError;
    StackTrace? apiStack;
    var htmlFailed = false;
    var source = 'failed';

    void releaseHtml() {
      if (!startHtml.isCompleted) startHtml.complete();
    }

    void failIfExhausted() {
      final error = apiError;
      if (htmlFailed && error != null && !result.isCompleted) {
        result.completeError(error, apiStack);
      }
    }

    void accept(LiveRoomDetail detail, String winner) {
      if (result.isCompleted) return;
      source = winner;
      result.complete(detail);
    }

    final Timer? hedge = _isHtmlChallengeActive
        ? null
        : Timer(htmlHedgeDelay, releaseHtml);
    unawaited(() async {
      try {
        accept(
          await _getRoomDetailByWebRidApi(
            webRid,
            onSignTime: (ms) => signMs += ms,
            cancel: apiCancel,
          ).timeout(apiDetailBudget),
          'api',
        );
      } catch (error, stack) {
        if (result.isCompleted) return;
        apiError = error;
        apiStack = stack;
        apiCancel.cancel('douyin_api_detail_aborted');
        releaseHtml();
        failIfExhausted();
      } finally {
        apiWatch.stop();
      }
    }());
    unawaited(() async {
      await startHtml.future;
      if (result.isCompleted) return;
      htmlWatch.start();
      try {
        accept(
          await _getRoomDetailByWebRidHtml(
            webRid,
            reuseSession: true,
            cancel: htmlCancel,
          ).timeout(htmlDetailBudget),
          'html',
        );
      } catch (error) {
        if (result.isCompleted) return;
        htmlFailed = true;
        htmlCancel.cancel('douyin_html_detail_aborted');
        CoreLog.w('抖音网页兜底失败：${error.runtimeType}');
        failIfExhausted();
      } finally {
        htmlWatch.stop();
      }
    }());
    try {
      return await result.future;
    } finally {
      hedge?.cancel();
      releaseHtml();
      if (source != 'api') apiCancel.cancel('douyin_api_detail_finished');
      if (source != 'html') htmlCancel.cancel('douyin_html_detail_finished');
      _recordDetailTrace(DouyinDetailTrace(
        roomId: webRid,
        source: source,
        apiMs: apiWatch.elapsedMilliseconds,
        htmlMs: htmlWatch.elapsedMicroseconds > 0
            ? htmlWatch.elapsedMilliseconds
            : null,
        signMs: signMs,
        usedFallback: source != 'api',
        error: source == 'failed' ? '${apiError.runtimeType}' : null,
      ));
    }
  }

  /// 通过WebRid访问直播间API，从API中获取直播间信息
  /// - [webRid] 直播间RID
  /// - 返回直播间信息
  Future<LiveRoomDetail> _getRoomDetailByWebRidApi(
    String webRid, {
    void Function(int ms)? onSignTime,
    CancelToken? cancel,
  }) async {
    // 读取房间信息
    var data = await _getRoomDataByApi(
      webRid,
      onSignTime: onSignTime,
      cancel: cancel,
    );

    var roomData = data["data"][0];
    final webPartition = douyinWebPartition(roomData, data);
    var userData = data["user"];
    final status = int.tryParse(roomData['status']?.toString() ?? '');
    if (status == null) throw StateError('抖音房间未返回直播状态');
    if (status != 2) {
      // A confirmed offline response is complete even without stream/owner fields.
      return _offlineRoomDetail(
        webRid,
        roomData,
        userData ?? roomData['owner'],
        data,
      );
    }
    var roomId = roomData["id_str"].toString();

    // 读取用户唯一ID，用于弹幕连接
    // 似乎这个参数不是必须的，先随机生成一个
    //var userUniqueId = await _getUserUniqueId(webRid);
    var userUniqueId = generateRandomNumber(12).toString();

    var owner = roomData["owner"];

    var stream = _normalizeStreamUrl(roomData['stream_url']);
    final webStreamRaw = roomData['web_stream_url'] ?? data['web_stream_url'];
    if (webStreamRaw != null) {
      final webStream = _normalizeStreamUrl(webStreamRaw);
      final bestWeb = _parsePlayQualities(webStream)
          .where((quality) => quality.isAvailable)
          .firstOrNull;
      final bestRoom = _parsePlayQualities(stream)
          .where((quality) => quality.isAvailable)
          .firstOrNull;
      if (bestWeb != null &&
          (bestRoom == null ||
              (strictQuality && bestWeb.sort >= bestRoom.sort))) {
        stream = webStream;
      }
    }

    // 主要是为了获取cookie,用于弹幕websocket连接
    var headers = await getRequestHeaders();
    return LiveRoomDetail(
      roomId: webRid,
      categoryName: douyinCategoryName(roomData, data),
      categoryId: douyinWebPartitionId(webPartition),
      leafCategoryName: firstCategoryName([webPartition?['title']]),
      webParentCategoryName: douyinWebParentCategoryName(roomData, data),
      title: roomData["title"].toString(),
      cover: _firstRoomImage(roomData['cover']),
      userName: (owner?['nickname'] ?? userData?['nickname'])?.toString() ?? '',
      userAvatar: _firstRoomImage(owner?['avatar_thumb'] ?? userData?['avatar_thumb']),
      online: int.tryParse('${roomData['room_view_stats']?['display_value']}') ?? 0,
      status: true,
      url: "https://live.douyin.com/$webRid",
      introduction: owner?["signature"]?.toString() ?? "",
      notice: "",
      danmakuData: DouyinDanmakuArgs(
        webRid: webRid,
        roomId: roomId,
        userId: userUniqueId,
        cookie: headers["cookie"],
      ),
      data: stream,
    );
  }

  String _firstRoomImage(dynamic image) {
    final urls = image?['url_list'];
    return urls is List && urls.isNotEmpty ? urls.first.toString() : '';
  }

  LiveRoomDetail _offlineRoomDetail(
    String webRid,
    Map room,
    dynamic user,
    Map context,
  ) {
    final partition = douyinWebPartition(room, context);
    final avatars = user?['avatar_thumb']?['url_list'];
    return LiveRoomDetail(
      roomId: webRid,
      status: false,
      online: 0,
      title: room['title']?.toString() ?? '',
      cover: '',
      userName: user?['nickname']?.toString() ?? '',
      userAvatar: avatars is List && avatars.isNotEmpty
          ? avatars.first.toString()
          : '',
      url: 'https://live.douyin.com/$webRid',
      categoryName: douyinCategoryName(room, context),
      categoryId: douyinWebPartitionId(partition),
      leafCategoryName: firstCategoryName([partition?['title']]),
      webParentCategoryName: douyinWebParentCategoryName(room, context),
    );
  }

  /// 通过WebRid访问直播间网页，从网页HTML中获取直播间信息
  /// - [webRid] 直播间RID
  /// - 返回直播间信息
  Future<LiveRoomDetail> _getRoomDetailByWebRidHtml(
    String webRid, {
    bool reuseSession = false,
    CancelToken? cancel,
  }) async {
    var roomData = await _getRoomDataByHtml(
      webRid,
      reuseSession: reuseSession,
      cancel: cancel,
    );
    var roomId = roomData["roomStore"]["roomInfo"]["room"]["id_str"].toString();
    var userUniqueId =
        roomData["userStore"]?["odin"]?["user_unique_id"]?.toString() ??
        generateRandomNumber(12).toString();

    final roomInfo = roomData["roomStore"]["roomInfo"];
    var room = roomInfo["room"];
    final webStream = roomInfo['web_stream_url'];
    var stream = room['stream_url'];
    if (webStream != null) {
      final bestWeb = _parsePlayQualities(webStream)
          .where((quality) => quality.isAvailable).firstOrNull;
      final bestRoom = _parsePlayQualities(stream)
          .where((quality) => quality.isAvailable).firstOrNull;
      if (bestWeb != null &&
          (bestRoom == null || (strictQuality && bestWeb.sort >= bestRoom.sort))) {
        stream = webStream;
      }
    }
    final webPartition = douyinWebPartition(
      room,
      roomData['roomStore']['roomInfo'],
    );
    var owner = room["owner"];
    var anchor = roomData["roomStore"]["roomInfo"]["anchor"];
    final status = int.tryParse(room['status']?.toString() ?? '');
    if (status == null) throw StateError('抖音网页未返回直播状态');
    if (status != 2) {
      return _offlineRoomDetail(
        webRid,
        room,
        anchor ?? owner,
        roomData['roomStore']['roomInfo'],
      );
    }
    // 主要是为了获取cookie,用于弹幕websocket连接
    var headers = await getRequestHeaders();
    final profile = owner ?? anchor;

    return LiveRoomDetail(
      roomId: webRid,
      categoryName: douyinCategoryName(room, roomData['roomStore']['roomInfo']),
      categoryId: douyinWebPartitionId(webPartition),
      leafCategoryName: firstCategoryName([webPartition?['title']]),
      webParentCategoryName: douyinWebParentCategoryName(
        room,
        roomData['roomStore']['roomInfo'],
      ),
      title: room["title"]?.toString() ?? "",
      cover: _firstRoomImage(room["cover"]),
      userName: profile?["nickname"]?.toString() ?? "",
      userAvatar: _firstRoomImage(profile?["avatar_thumb"]),
      online: int.tryParse('${room["room_view_stats"]?["display_value"]}') ?? 0,
      status: true,
      url: "https://live.douyin.com/$webRid",
      introduction: owner?["signature"]?.toString() ?? "",
      notice: "",
      danmakuData: DouyinDanmakuArgs(
        webRid: webRid,
        roomId: roomId,
        userId: userUniqueId,
        cookie: headers["cookie"],
      ),
      data: _normalizeStreamUrl(stream),
    );
  }

  /// 读取用户的唯一ID
  /// - [webRid] 直播间RID
  // ignore: unused_element
  Future<String> _getUserUniqueId(String webRid) async {
    try {
      var webInfo = await _getRoomDataByHtml(webRid);
      return webInfo["userStore"]["odin"]["user_unique_id"].toString();
    } catch (e) {
      return generateRandomNumber(12).toString();
    }
  }

  /// 进入直播间前需要先获取cookie
  /// - [webRid] 直播间RID
  Future<String> _getWebCookie(
    String webRid, {
    CancelToken? cancel,
  }) async {
    final requestHeaders = await getRequestHeaders();
    var headResp = await HttpClient.instance.head(
      "https://live.douyin.com/$webRid",
      header: requestHeaders,
      cancel: cancel,
      receiveTimeout: htmlConnectTimeout,
      sendTimeout: htmlConnectTimeout,
      allowRetry: false,
    );
    return _mergeCookies(
      requestHeaders['cookie'] as String,
      (headResp.headers['set-cookie'] ?? []).where(
        (value) =>
            value.startsWith('ttwid=') ||
            value.startsWith('__ac_nonce=') ||
            value.startsWith('msToken='),
      ),
    );
  }

  /// 通过webRid获取直播间Web信息
  /// - [webRid] 直播间RID
  Future<Map> _getRoomDataByHtml(
    String webRid, {
    bool reuseSession = false,
    CancelToken? cancel,
  }) async {
    Future<Map> load(String cookie) async {
      final result = await HttpClient.instance.getTextBounded(
        "https://live.douyin.com/$webRid",
        queryParameters: {},
        header: {
          "Authority": kDefaultAuthority,
          "Referer": kDefaultReferer,
          "Cookie": cookie,
          "User-Agent": kDefaultUserAgent,
        },
        maxBytes: htmlMaxBytes,
        connectTimeout: htmlConnectTimeout,
        receiveTimeout: htmlReceiveTimeout,
        totalTimeout: htmlDetailBudget,
        cancel: cancel,
      );
      return _parseRoomPage(result);
    }
    if (reuseSession) {
      final session = await getRequestHeaders();
      try {
        return await load(session['cookie'] as String);
      } catch (error) {
        if (cancel?.isCancelled == true ||
            (error is CoreError &&
                error.kind != CoreErrorKind.parse &&
                error.kind != CoreErrorKind.auth)) {
          rethrow;
        }
        // A page without usable data may need a fresh visitor cookie.
      }
    }
    return load(await _getWebCookie(webRid, cancel: cancel));
  }

  static bool _isChallengePage(String html) {
    if (html.contains('验证码中间页') ||
        html.contains('verifycenter') ||
        html.contains('TTGCaptcha') ||
        html.contains('baxia-dialog') ||
        html.contains('captcha_container')) {
      return true;
    }
    final titleMatch = RegExp(
      r'<title[^>]*>(.*?)</title>',
      caseSensitive: false,
      dotAll: true,
    ).firstMatch(html);
    if (titleMatch != null &&
        titleMatch.group(1)!.contains('验证') &&
        !html.contains('__pace_f') &&
        !html.contains('__next_f')) {
      return true;
    }
    return false;
  }

  Map _parseRoomPage(String result) {
    // 先解码脚本中的 JSON 字符串，避免手动反转义破坏标题等字段。
    final matches = RegExp(
      r'self\.__(?:next|pace)_f\.push\(\s*\[\s*\d+\s*,\s*("(?:\\.|[^"\\])*")\s*\]\s*\)',
    ).allMatches(result);
    final chunks = <String>[];
    for (final match in matches) {
      try {
        chunks.add(json.decode(match.group(1)!) as String);
      } on FormatException {
        // Other scripts may still contain usable room data.
      }
    }
    for (final payload in chunks) {
      try {
        final start = RegExp(r'\{\s*"state"\s*:').firstMatch(payload)?.start;
        if (start == null) continue;
        var depth = 0;
        var inString = false;
        var escaped = false;
        for (var i = start; i < payload.length; i++) {
          final char = payload[i];
          if (inString) {
            if (escaped) {
              escaped = false;
            } else if (char == r'\') {
              escaped = true;
            } else if (char == '"') {
              inString = false;
            }
          } else if (char == '"') {
            inString = true;
          } else if (char == '{') {
            depth++;
          } else if (char == '}' && --depth == 0) {
            final data = json.decode(payload.substring(start, i + 1)) as Map;
            final state = data['state'];
            final store = state is Map ? state['roomStore'] : null;
            final info = store is Map ? store['roomInfo'] : null;
            if (info is Map && info['room'] is Map) {
              _resolveWebStreamData(info, chunks);
              return state as Map;
            }
            break;
          }
        }
      } on FormatException {
        // 页面可能包含多个数据块，继续查找有效的房间数据。
        continue;
      }
    }
    if (_isChallengePage(result)) {
      _htmlChallengeCooldownUntil = clock().add(htmlChallengeCooldown);
      throw CoreError('抖音网页触发风控校验', kind: CoreErrorKind.rateLimit);
    }
    throw CoreError('抖音网页未返回有效直播间数据，可能需要验证或页面结构已变化',
        kind: CoreErrorKind.parse);
  }

  void _resolveWebStreamData(Map roomInfo, List<String> chunks) {
    final pulls = <Map>[];
    for (final item in [roomInfo['room']['stream_url'], roomInfo['web_stream_url']]) {
      if (item is! Map) continue;
      final sdk = item['live_core_sdk_data'];
      final pull = sdk is Map ? sdk['pull_data'] : null;
      final data = pull is Map ? pull['stream_data'] : null;
      if (data is String && RegExp(r'^\$[0-9a-f]+$').hasMatch(data)) {
        pulls.add(pull as Map);
      }
    }
    if (pulls.isEmpty) return;
    // React's T records specify the length in UTF-8 bytes and may span scripts.
    final bytes = utf8.encode(chunks.join());
    final records = latin1.decode(bytes);
    for (final pull in pulls) {
      final id = (pull['stream_data'] as String).substring(1);
      final match = RegExp('(?:^|\\n|})$id:T([0-9a-f]+),').firstMatch(records);
      if (match == null) continue;
      final length = int.tryParse(match[1]!, radix: 16);
      if (length == null || length > bytes.length - match.end) continue;
      try {
        final value = utf8.decode(bytes.sublist(match.end, match.end + length));
        final decoded = json.decode(value);
        if (decoded is Map && decoded['data'] is Map) pull['stream_data'] = decoded;
      } on FormatException {
        // A malformed record must not invalidate the rest of the room metadata.
      }
    }
  }

  Future<LiveSubCategory?> getRoomGameCategory(String webRid) async {
    final data = await _getRoomDataByHtml(webRid);
    final roadMap = data["roomStore"]?["roomInfo"]?["partition_road_map"];
    final parent = roadMap?["partition"];
    final game = roadMap?["sub_partition"]?["partition"];
    if (parent == null || game == null) return null;
    final gameId = game["id_str"]?.toString() ?? "";
    if (gameId.isEmpty) return null;
    return LiveSubCategory(
      id: '$gameId,${game["type"]}',
      parentId: '${parent["id_str"]},${parent["type"]}',
      name: game["title"]?.toString().isNotEmpty == true
          ? game["title"].toString()
          : parent["title"]?.toString() ?? "同类游戏",
    );
  }

  Uri _buildWebEnterUri(String webRid) {
    return Uri.parse("https://live.douyin.com/webcast/room/web/enter/").replace(
      scheme: "https",
      port: 443,
      queryParameters: {
        "aid": '6383',
        "app_name": "douyin_web",
        "live_id": '1',
        "device_platform": "web",
        "language": "zh-CN",
        "browser_language": "zh-CN",
        "browser_platform": "Win32",
        "browser_name": "Chrome",
        "browser_version": "125.0.0.0",
        "web_rid": webRid,
      },
    );
  }

  Future<Map> _loadWebEnterData(
    String url,
    Map<String, dynamic> requestHeaders, {
    CancelToken? cancel,
    Duration timeout = const Duration(milliseconds: 3500),
    bool allowRetry = false,
  }) async {
    final result = await HttpClient.instance.getJson(
      url,
      header: requestHeaders,
      cancel: cancel,
      receiveTimeout: timeout,
      sendTimeout: timeout,
      allowRetry: allowRetry,
    );
    final data = result is Map ? result['data'] : null;
    final rooms = data is Map ? data['data'] : null;
    if (rooms is! List || rooms.isEmpty || rooms.first is! Map) {
      throw CoreError('抖音直播间接口未返回有效数据', kind: CoreErrorKind.parse);
    }
    return data as Map;
  }

  /// 关注刷新专用轻量接口：走签名 enter API，开启底层连接故障单次重试；
  /// 命中 444/空响应时，可在调用方的总预算内刷新访客会话并重试。
  Future<Map> _getFollowRoomDataByApi(String webRid, CancelToken cancel) async {
    final requestHeader = {
      ...await getRequestHeaders(),
      "Referer": "https://live.douyin.com/$webRid",
    };
    final uri = _buildWebEnterUri(webRid);
    try {
      return await _loadWebEnterData(
        await DouyinSign.getAbogusUrlAsync(uri.toString(), kDefaultUserAgent),
        requestHeader,
        cancel: cancel,
        allowRetry: true,
      );
    } catch (error) {
      final isEmptyData =
          error is FormatException ||
          (error is CoreError && error.kind == CoreErrorKind.parse);
      final is444 = error is CoreError && error.statusCode == 444;
      if (!isEmptyData && !is444) {
        rethrow;
      }
      final retryAfter = error is CoreError ? error.retryAfter : null;
      if (retryAfter != null && retryAfter > Duration.zero) {
        const cap = Duration(seconds: 2);
        await Future<void>.delayed(retryAfter > cap ? cap : retryAfter);
      }
      if (cancel.isCancelled) rethrow;
      try {
        await _refreshVisitorCookie();
      } catch (refreshError) {
        CoreLog.error(refreshError);
      }
      if (cancel.isCancelled) rethrow;
      final refreshedHeaders = {
        ...await getRequestHeaders(),
        'Referer': 'https://live.douyin.com/$webRid',
      };
      return _loadWebEnterData(
        await DouyinSign.getAbogusUrlAsync(uri.toString(), kDefaultUserAgent),
        refreshedHeaders,
        cancel: cancel,
        allowRetry: true,
      );
    }
  }

  /// 通过webRid获取直播间Web信息
  /// - [webRid] 直播间RID
  Future<Map> _getRoomDataByApi(
    String webRid, {
    void Function(int ms)? onSignTime,
    CancelToken? cancel,
  }) async {
    void ensureNotCancelled() {
      if (cancel?.isCancelled == true) {
        throw CoreError('发送GET请求失败（cancel）');
      }
    }

    Future<String> signUrl(String target) async {
      ensureNotCancelled();
      final sw = Stopwatch()..start();
      final signed =
          await DouyinSign.getAbogusUrlAsync(target, kDefaultUserAgent);
      sw.stop();
      onSignTime?.call(sw.elapsedMilliseconds);
      ensureNotCancelled();
      return signed;
    }

    // 提前获取 headers
    var requestHeader = await getRequestHeaders();

    // 使用动态 Referer（包含房间号，参考 DouyinLiveRecorder）
    requestHeader["Referer"] = "https://live.douyin.com/$webRid";

    var uri = _buildWebEnterUri(webRid);
    var requestUrl = await signUrl(uri.toString());

    bool isEmptyOrBlocked(Object err) =>
        err is FormatException ||
        (err is CoreError &&
            (err.kind == CoreErrorKind.parse || err.statusCode == 444));

    try {
      return await _loadWebEnterData(requestUrl, requestHeader, cancel: cancel);
    } catch (error) {
      ensureNotCancelled();
      if (!isEmptyOrBlocked(error)) {
        rethrow;
      }
      // 空响应或 444 时更新访客会话，先尝试现有备用请求。
      try {
        await _refreshVisitorCookie();
      } catch (refreshError) {
        CoreLog.error(refreshError);
      }
      ensureNotCancelled();
      final refreshedHeaders = {
        ...await getRequestHeaders(),
        'Referer': 'https://live.douyin.com/$webRid',
      };
      try {
        return await _loadWebEnterData(
          uri.toString(),
          refreshedHeaders,
          cancel: cancel,
        );
      } catch (fallbackError, stackTrace) {
        ensureNotCancelled();
        if (!isEmptyOrBlocked(fallbackError)) {
          rethrow;
        }
        // 备用请求也被拒绝时，新会话重新签名一次，不复用失败的签名。
        try {
          return await _loadWebEnterData(
            await signUrl(uri.toString()),
            refreshedHeaders,
            cancel: cancel,
          );
        } catch (signedError) {
          CoreLog.error(signedError);
          Error.throwWithStackTrace(fallbackError, stackTrace);
        }
      }
    }
  }

  /// 通过roomId获取直播间信息
  /// - [roomId] 直播间ID
  Future<Map> _getRoomDataByRoomId(String roomId) async {
    var result = await HttpClient.instance.getJson(
      'https://webcast.amemv.com/webcast/room/reflow/info/',
      queryParameters: {
        "type_id": 0,
        "live_id": 1,
        "room_id": roomId,
        "sec_user_id": "",
        "version_code": "99.99.99",
        "app_id": 6383,
      },
      header: await getRequestHeaders(),
    );
    return result;
  }

  @override
  Future<List<LivePlayQuality>> getPlayQualites({
    required LiveRoomDetail detail,
  }) async {
    final primary = _parsePlayQualities(detail.data);
    final args = detail.danmakuData;
    if (!detail.status ||
        args is! DouyinDanmakuArgs ||
        (primary.isNotEmpty && primary.first.isAvailable)) {
      return primary;
    }
    // 网页接口处于验证码冷却且 API 已有可播档位时，不再重复碰撞验证码页阻塞开播。
    if (_isHtmlChallengeActive && primary.any((q) => q.isAvailable)) {
      return primary;
    }
    final cancel = CancelToken();
    try {
      final web = await _getRoomDetailByWebRidHtml(
        args.webRid, reuseSession: true, cancel: cancel,
      ).timeout(htmlDetailBudget);
      final webArgs = web.danmakuData;
      if (!web.status || webArgs is! DouyinDanmakuArgs ||
          webArgs.roomId != args.roomId) return primary;
      final merged = {for (final tier in primary) tier.quality: tier};
      for (final tier in _parsePlayQualities(web.data)) {
        if (tier.isAvailable && merged[tier.quality]?.isAvailable != true) {
          merged[tier.quality] = tier;
        }
      }
      return merged.values.toList()..sort((a, b) => b.sort.compareTo(a.sort));
    } catch (error) {
      CoreLog.w('抖音网页画质补查失败：${error.runtimeType}');
      return primary;
    } finally {
      cancel.cancel('douyin_quality_lookup_finished');
    }
  }

  static Map? decodeStreamDataValue(dynamic raw) {
    dynamic current = raw;
    for (var depth = 0; depth < 2 && current is String; depth++) {
      final trimmed = current.replaceFirst('\uFEFF', '').trim();
      if (trimmed.isEmpty) return null;
      if (!trimmed.startsWith('{') && !trimmed.startsWith('"')) {
        return null;
      }
      try {
        current = json.decode(trimmed);
      } on FormatException {
        return null;
      }
    }
    if (current is Map && current['data'] is Map) {
      return current;
    }
    return null;
  }

  static dynamic _normalizeStreamUrl(dynamic rawStreamUrl) {
    if (rawStreamUrl is! Map) return rawStreamUrl;
    final liveCoreData = rawStreamUrl['live_core_sdk_data'];
    if (liveCoreData is! Map) return rawStreamUrl;
    final pullData = liveCoreData['pull_data'];
    if (pullData is! Map) return rawStreamUrl;
    final rawStreamData = pullData['stream_data'];
    if (rawStreamData is Map) return rawStreamUrl;
    final decoded = decodeStreamDataValue(rawStreamData);
    if (decoded == null) return rawStreamUrl;
    return <String, dynamic>{
      ...rawStreamUrl.map((k, v) => MapEntry(k.toString(), v)),
      'live_core_sdk_data': <String, dynamic>{
        ...liveCoreData.map((k, v) => MapEntry(k.toString(), v)),
        'pull_data': <String, dynamic>{
          ...pullData.map((k, v) => MapEntry(k.toString(), v)),
          'stream_data': decoded,
        },
      },
    };
  }

  List<LivePlayQuality> _parsePlayQualities(dynamic data) {
    List<LivePlayQuality> qualities = [];

    try {
      if (data is! Map) return qualities;
      var liveCoreData = data["live_core_sdk_data"];

      if (liveCoreData == null) {
        return qualities;
      }

      var pullData = liveCoreData["pull_data"];

      if (pullData == null) {
        return qualities;
      }

      var options = pullData["options"];

      var qulityList = options?["qualities"];
      if (qulityList is! List) {
        return qualities;
      }

      final decoded = decodeStreamDataValue(pullData["stream_data"]);

      if (decoded is! Map || decoded['data'] is! Map) {
        final flvMap = data["flv_pull_url"];
        final hlsMap = data["hls_pull_url_map"];
        final flvList = flvMap is Map
            ? flvMap.values.whereType<String>().toList()
            : const <String>[];
        final hlsList = hlsMap is Map
            ? hlsMap.values.whereType<String>().toList()
            : const <String>[];
        if (flvList.isEmpty && hlsList.isEmpty) {
          return qualities;
        }
        for (var quality in qulityList) {
          if (quality is! Map) continue;
          final levelRaw = quality["level"];
          final level = levelRaw is int
              ? levelRaw
              : int.tryParse(levelRaw?.toString() ?? '') ?? 0;
          List<String> urls = [];
          var flvIndex = flvList.length - level;
          if (flvIndex >= 0 && flvIndex < flvList.length) {
            urls.add(flvList[flvIndex]);
          }
          var hlsIndex = hlsList.length - level;
          if (hlsIndex >= 0 && hlsIndex < hlsList.length) {
            urls.add(hlsList[hlsIndex]);
          }
          var qualityItem = LivePlayQuality(
            quality: quality["name"]?.toString() ?? '',
            sort: level,
            frameRate: metadataFrameRate(quality),
            data: urls,
          );
          if (urls.isNotEmpty) {
            qualities.add(qualityItem);
          }
        }
      } else {
        final qualityData = decoded['data'] as Map;
        final streams =
            <String, ({LivePlayQuality quality, Set<String> urls, Map stream})>{};

        for (var quality in qulityList) {
          if (quality is! Map) continue;
          final key = quality["sdk_key"];
          final stream = qualityData[key];
          if (stream is! Map && !strictQuality) continue;
          final urls = <String>{};
          // Try the alternate CDN before switching transports.
          for (final format in ['flv', 'hls']) {
            for (final route in ['main', 'backup']) {
              final endpoint = stream is Map ? stream[route] : null;
              final url = endpoint is Map ? endpoint[format] : null;
              if (url is! String) continue;
              final uri = Uri.tryParse(url);
              if (uri != null &&
                  uri.host.isNotEmpty &&
                  (uri.scheme == 'http' || uri.scheme == 'https')) {
                urls.add(url);
              }
            }
          }

          var qualityItem = LivePlayQuality(
            quality: quality["name"],
            sort: quality["level"],
            frameRate:
                metadataFrameRate(quality) ??
                _streamFrameRate(stream is Map ? stream["main"] : null) ??
                _streamFrameRate(stream is Map ? stream["backup"] : null),
            isAvailable: urls.isNotEmpty,
            data: urls.toList(),
          );
          if (urls.isNotEmpty || strictQuality) {
            qualities.add(qualityItem);
            if (key is String && stream is Map && urls.isNotEmpty) {
              streams[key] = (quality: qualityItem, urls: urls, stream: stream);
            }
          }
        }

        if (strictQuality) {
          final preDedup = List<LivePlayQuality>.of(qualities);
          // A URL shared by different tiers cannot establish the higher tier.
          final lowerRoutes = <Uri>{};
          final order = List<int>.generate(qualities.length, (i) => i)
            ..sort((a, b) => qualities[a].sort.compareTo(qualities[b].sort));
          for (final i in order) {
            final quality = qualities[i];
            final urls = List<String>.from(quality.data);
            final distinct = urls
                .where((url) => !lowerRoutes.contains(_qualityRouteKey(url)))
                .toList();
            lowerRoutes.addAll(urls.map(_qualityRouteKey));
            qualities[i] = LivePlayQuality(
              quality: quality.quality,
              sort: quality.sort,
              frameRate: quality.frameRate,
              data: distinct,
              isAvailable: distinct.isNotEmpty,
            );
          }
          if (!qualities.any((q) => q.isAvailable) &&
              preDedup.any((q) => q.isAvailable)) {
            qualities
              ..clear()
              ..addAll(preDedup);
          }
        }

        // 原画有时重复下发某个低档的全部地址。独立原画流始终保留。
        final original = streams['origin'];
        if (!strictQuality && original != null) {
          for (final entry in streams.entries) {
            final alias = entry.value;
            if (entry.key == 'origin' ||
                alias.quality.sort >= original.quality.sort ||
                alias.urls.length != original.urls.length ||
                !alias.urls.containsAll(original.urls)) {
              continue;
            }
            var selected = alias;
            final originalPixels = _streamPixels(original.stream) ??
                _streamPixels(alias.stream);
            if (originalPixels != null) {
              var bestPixels = originalPixels;
              for (final candidate in streams.values) {
                if (candidate.urls.any(original.urls.contains)) continue;
                final pixels = _streamPixels(candidate.stream);
                if (pixels != null && pixels > bestPixels) {
                  bestPixels = pixels;
                  selected = candidate;
                }
              }
            }
            final index = qualities.indexOf(original.quality);
            qualities[index] = LivePlayQuality(
              quality: original.quality.quality,
              sort: original.quality.sort,
              frameRate: selected.quality.frameRate,
              data: LivePlayUrl(
                urls: selected.urls.toList(),
                actualQuality: selected.quality.quality,
              ),
            );
            break;
          }
        }
      }
    } catch (e) {
      CoreLog.error('抖音清晰度解析失败：${e.runtimeType}');
    }
    // var qualityData = json.decode(
    //     data["live_core_sdk_data"]["pull_data"]["stream_data"])["data"];

    qualities.sort((a, b) => b.sort.compareTo(a.sort));
    _logDebug("获取到的画质列表: ${qualities.map((q) => q.quality).toList()}");
    return qualities;
  }

  Uri _qualityRouteKey(String url) {
    final uri = Uri.parse(url);
    final parameters = uri.queryParametersAll;
    final keys = parameters.keys.toList()..sort();
    return uri.replace(queryParameters: {
      for (final key in keys) key: parameters[key],
    });
  }

  double? _streamFrameRate(dynamic main) {
    final direct = metadataFrameRate(main);
    return direct ?? metadataFrameRate(_streamParams(main));
  }

  Map? _streamParams(dynamic route) {
    if (route is! Map) return null;
    final params = route['sdk_params'];
    try {
      final decoded = params is String ? json.decode(params) : params;
      return decoded is Map ? decoded : null;
    } on FormatException {
      return null;
    }
  }

  int? _streamPixels(Map stream) {
    final size = _streamParams(stream['main'])?['resolution'] ??
        _streamParams(stream['backup'])?['resolution'];
    if (size is! String) return null;
    final match = RegExp(r'^(\d+)\s*[xX×]\s*(\d+)$').firstMatch(size.trim());
    if (match == null) return null;
    final width = int.tryParse(match[1]!) ?? 0;
    final height = int.tryParse(match[2]!) ?? 0;
    return width > 0 && height > 0 ? width * height : null;
  }

  @override
  Future<LivePlayUrl> getPlayUrls({
    required LiveRoomDetail detail,
    required LivePlayQuality quality,
  }) async {
    final data = quality.data;
    // 返回列表的副本，防止外部 clear() 影响原始数据
    return data is LivePlayUrl
        ? LivePlayUrl(urls: [...data.urls], actualQuality: data.actualQuality)
        : LivePlayUrl(urls: List<String>.from(data));
  }

  @override
  Future<LiveSearchRoomResult> searchRooms(
    String keyword, {
    int page = 1,
  }) async {
    String serverUrl = "https://www.douyin.com/aweme/v1/web/live/search/";
    var uri = Uri.parse(serverUrl).replace(
      scheme: "https",
      port: 443,
      queryParameters: {
        "device_platform": "webapp",
        "aid": "6383",
        "channel": "channel_pc_web",
        "search_channel": "aweme_live",
        "keyword": keyword,
        "search_source": "switch_tab",
        "query_correct_type": "1",
        "is_filter_search": "0",
        "from_group_id": "",
        "offset": ((page - 1) * 10).toString(),
        "count": "10",
        "pc_client_type": "1",
        "version_code": "170400",
        "version_name": "17.4.0",
        "cookie_enabled": "true",
        "screen_width": "1980",
        "screen_height": "1080",
        "browser_language": "zh-CN",
        "browser_platform": "Win32",
        "browser_name": "Edge",
        "browser_version": "125.0.0.0",
        "browser_online": "true",
        "engine_name": "Blink",
        "engine_version": "125.0.0.0",
        "os_name": "Windows",
        "os_version": "10",
        "cpu_core_num": "12",
        "device_memory": "8",
        "platform": "PC",
        "downlink": "10",
        "effective_type": "4g",
        "round_trip_time": "100",
        "webid": "7382872326016435738",
      },
    );
    //var requlestUrl = await getAbogusUrl(uri.toString());
    var requlestUrl = uri.toString();
    var headResp = await HttpClient.instance.head(
      'https://live.douyin.com',
      header: headers,
    );
    var dyCookie = "";
    headResp.headers["set-cookie"]?.forEach((element) {
      var cookie = element.split(";")[0];
      if (cookie.contains("ttwid")) {
        dyCookie += "$cookie;";
      }
      if (cookie.contains("__ac_nonce")) {
        dyCookie += "$cookie;";
      }
    });

    var result = await HttpClient.instance.getJson(
      requlestUrl,
      queryParameters: {},
      header: {
        "Authority": 'www.douyin.com',
        'accept': 'application/json, text/plain, */*',
        'accept-language': 'zh-CN,zh;q=0.9,en;q=0.8',
        'cookie': dyCookie,
        'priority': 'u=1, i',
        'referer':
            'https://www.douyin.com/search/${Uri.encodeComponent(keyword)}?type=live',
        'sec-ch-ua':
            '"Microsoft Edge";v="125", "Chromium";v="125", "Not.A/Brand";v="24"',
        'sec-ch-ua-mobile': '?0',
        'sec-ch-ua-platform': '"Windows"',
        'sec-fetch-dest': 'empty',
        'sec-fetch-mode': 'cors',
        'sec-fetch-site': 'same-origin',
        'user-agent': kDefaultUserAgent,
      },
    );
    if (result == "" || result == 'blocked') {
      throw Exception("抖音直播搜索被限制，请稍后再试");
    }
    var items = <LiveRoomItem>[];
    for (var item in result["data"] ?? []) {
      var itemData = json.decode(item["lives"]["rawdata"].toString());
      var roomItem = LiveRoomItem(
        roomId: itemData["owner"]["web_rid"].toString(),
        title: itemData["title"].toString(),
        cover: itemData["cover"]["url_list"][0].toString(),
        userName: itemData["owner"]["nickname"].toString(),
        online: int.tryParse(itemData["stats"]["total_user"].toString()) ?? 0,
      );
      items.add(roomItem);
    }
    return LiveSearchRoomResult(hasMore: items.length >= 10, items: items);
  }

  @override
  Future<LiveSearchAnchorResult> searchAnchors(
    String keyword, {
    int page = 1,
  }) async {
    throw Exception("抖音暂不支持搜索主播，请直接搜索直播间");
  }

  @override
  Future<bool> getLiveStatus({required String roomId}) async {
    var result = await getRoomDetail(roomId: roomId);
    return result.status;
  }

  LiveFollowStatus _resolveDouyinFollowStatus({
    required bool isLive,
    required String resolvedRoomId,
    required int online,
    String? title,
    String? showTime,
    String? leafCategoryName,
    String? categoryId,
    String? parentCategoryName,
  }) {
    if (!isLive) {
      return LiveFollowStatus(
        isLive: false,
        resolvedRoomId: resolvedRoomId,
        needsDetailFallback: false,
      );
    }
    final trimmedLeaf = leafCategoryName?.trim();
    if (trimmedLeaf != null && trimmedLeaf.isNotEmpty && trimmedLeaf != '游戏') {
      return LiveFollowStatus(
        isLive: true,
        resolvedRoomId: resolvedRoomId,
        online: online > 0 ? online : null,
        categoryName: trimmedLeaf,
        showTime: showTime,
        title: title,
        categoryId: categoryId,
        parentCategoryName: parentCategoryName,
        needsDetailFallback: false,
      );
    }
    if (categoryId != null && _webPartitionNames.containsKey(categoryId)) {
      final cached = _webPartitionNames[categoryId]!;
      final resolved = cached != '游戏'
          ? cached
          : ((parentCategoryName?.trim().isNotEmpty == true)
              ? parentCategoryName!.trim()
              : '其他');
      return LiveFollowStatus(
        isLive: true,
        resolvedRoomId: resolvedRoomId,
        online: online > 0 ? online : null,
        categoryName: resolved,
        showTime: showTime,
        title: title,
        categoryId: categoryId,
        parentCategoryName: parentCategoryName,
        needsDetailFallback: false,
      );
    }
    if (categoryId == null) {
      final fallback =
          (parentCategoryName?.trim().isNotEmpty == true)
              ? parentCategoryName!.trim()
              : '其他';
      return LiveFollowStatus(
        isLive: true,
        resolvedRoomId: resolvedRoomId,
        online: online > 0 ? online : null,
        categoryName: fallback,
        showTime: showTime,
        title: title,
        needsDetailFallback: false,
      );
    }
    // 命中“游戏”且尚未加载网页分类映射时，只做轻量的二级分类查表，不再重拉房间详情。
    return LiveFollowStatus(
      isLive: true,
      resolvedRoomId: resolvedRoomId,
      online: online > 0 ? online : null,
      showTime: showTime,
      title: title,
      categoryId: categoryId,
      parentCategoryName: parentCategoryName,
      needsDetailFallback: true,
    );
  }

  LiveFollowStatus _buildFollowStatusFromRoom({
    required String webRid,
    required bool isLive,
    required Map room,
    required Map? webPartition,
    required Map? context,
  }) {
    final onlineVal =
        int.tryParse('${room['room_view_stats']?['display_value']}') ?? 0;
    return _resolveDouyinFollowStatus(
      isLive: isLive,
      resolvedRoomId: webRid,
      online: onlineVal,
      title: room['title']?.toString(),
      leafCategoryName: firstCategoryName([webPartition?['title']]),
      categoryId: douyinWebPartitionId(webPartition),
      parentCategoryName: douyinWebParentCategoryName(room, context),
    );
  }

  LiveFollowStatus _followStatusFromDetail(LiveRoomDetail detail) =>
      _resolveDouyinFollowStatus(
        isLive: detail.status,
        resolvedRoomId: detail.roomId,
        online: detail.online,
        title: detail.title,
        showTime: detail.showTime,
        leafCategoryName: detail.leafCategoryName,
        categoryId: detail.categoryId,
        parentCategoryName: detail.webParentCategoryName,
      );

  @override
  Future<LiveFollowStatus> getFollowStatus({required String roomId}) async {
    if (runtimeType != DouyinSite) {
      return _followStatusFromDetail(await getRoomDetail(roomId: roomId));
    }
    var webRid = roomId;
    if (roomId.length > 16) {
      final reflow = await _getRoomDataByRoomId(roomId);
      final room = reflow['data']?['room'];
      if (room is! Map) {
        throw CoreError('抖音房间未返回数据', kind: CoreErrorKind.parse);
      }
      webRid = room['owner']?['web_rid']?.toString() ?? roomId;
      final status = int.tryParse(room['status']?.toString() ?? '');
      if (status == null) {
        throw CoreError('抖音房间未返回直播状态', kind: CoreErrorKind.parse);
      }
      if (status != 4) {
        final context = reflow['data'] is Map ? reflow['data'] as Map : null;
        return _buildFollowStatusFromRoom(
          webRid: webRid,
          isLive: status == 2,
          room: room,
          webPartition: douyinWebPartition(room, context),
          context: context,
        );
      }
    }

    final Map data;
    final apiCancel = CancelToken();
    try {
      data = await _getFollowRoomDataByApi(webRid, apiCancel).timeout(
        const Duration(milliseconds: 3500),
        onTimeout: () => throw CoreError(
          '抖音关注状态请求超时', kind: CoreErrorKind.timeout,
        ),
      );
    } on CoreError catch (error, stack) {
      if (error.kind != CoreErrorKind.connection &&
          error.kind != CoreErrorKind.timeout) rethrow;
      apiCancel.cancel('douyin_follow_api_aborted');
      final cancel = CancelToken();
      try {
        final detail = await _getRoomDetailByWebRidHtml(
          webRid, reuseSession: true, cancel: cancel,
        ).timeout(htmlDetailBudget);
        return _followStatusFromDetail(detail);
      } catch (_) {
        Error.throwWithStackTrace(error, stack);
      } finally {
        cancel.cancel('douyin_follow_page_finished');
      }
    } finally {
      apiCancel.cancel('douyin_follow_api_finished');
    }
    final rooms = data['data'];
    final roomData = rooms is List && rooms.isNotEmpty ? rooms.first : null;
    if (roomData is! Map) {
      throw CoreError('抖音房间未返回直播数据', kind: CoreErrorKind.parse);
    }
    final status = int.tryParse(roomData['status']?.toString() ?? '');
    if (status == null) {
      throw CoreError('抖音房间未返回直播状态', kind: CoreErrorKind.parse);
    }
    return _buildFollowStatusFromRoom(
      webRid: webRid,
      isLive: status == 2,
      room: roomData,
      webPartition: douyinWebPartition(roomData, data),
      context: data,
    );
  }

  @override
  bool get supportsFollowStatusBatch => false;

  @override
  Future<Map<String, LiveFollowStatus>> getFollowStatusBatch({
    required List<String> roomIds,
  }) async {
    return const {};
  }

  @override
  Future<List<LiveSuperChatMessage>> getSuperChatMessage({
    required String roomId,
  }) {
    return Future.value(<LiveSuperChatMessage>[]);
  }

  //生成指定长度的16进制随机字符串
  String generateRandomString(int length) {
    var random = Random.secure();
    var values = List<int>.generate(length, (i) => random.nextInt(16));
    StringBuffer stringBuffer = StringBuffer();
    for (var item in values) {
      stringBuffer.write(item.toRadixString(16));
    }
    return stringBuffer.toString();
  }

  // 生成随机的数字
  int generateRandomNumber(int length) {
    var random = Random.secure();
    var values = List<int>.generate(length, (i) => random.nextInt(10));
    StringBuffer stringBuffer = StringBuffer();
    for (var item in values) {
      stringBuffer.write(item);
    }
    return int.tryParse(stringBuffer.toString()) ??
        Random().nextInt(1000000000);
  }
}
