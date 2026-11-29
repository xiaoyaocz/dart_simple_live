import 'dart:convert';

import 'package:simple_live_core/simple_live_core.dart';
import 'package:test/test.dart';

void main() {
  group('DouyinCookieHelper.extractTtwid', () {
    test('extracts only ttwid from a complete Cookie header', () {
      expect(
        DouyinCookieHelper.extractTtwid(
          'sessionid=fake-session; ttwid=playback-token; msToken=fake-token',
        ),
        'ttwid=playback-token',
      );
    });

    test('accepts copied header text and ignores missing ttwid', () {
      expect(
        DouyinCookieHelper.extractTtwid(
          'Accept: application/json\nCookie: ttwid=from-header; sid_guard=x',
        ),
        'ttwid=from-header',
      );
      expect(DouyinCookieHelper.extractTtwid('sessionid=fake-session'), isNull);
    });
  });

  group('DouyinSite request headers', () {
    test(
      'uses a fresh minimal Cookie for playback and the full Cookie for search',
      () async {
        final site = DouyinSite()
          ..cookie =
              'sessionid=fake-session; ttwid=playback-token; msToken=fake-token';

        final playbackHeaders = await site.getRequestHeaders();
        expect(playbackHeaders['cookie'], 'ttwid=playback-token');
        expect(playbackHeaders['cookie'], isNot(contains('sessionid')));
        playbackHeaders['Referer'] = 'https://invalid.example';

        final nextPlaybackHeaders = await site.getRequestHeaders();
        expect(nextPlaybackHeaders['Referer'], DouyinSite.kDefaultReferer);

        final searchHeaders = await site.getRequestHeaders(
          includeFullCookie: true,
        );
        expect(searchHeaders['cookie'], contains('sessionid=fake-session'));
        expect(searchHeaders['cookie'], contains('ttwid=playback-token'));
      },
    );

    test(
      'uses the anonymous default when the custom Cookie has no ttwid',
      () async {
        final site = DouyinSite()..cookie = 'sessionid=fake-session';

        final playbackHeaders = await site.getRequestHeaders();
        expect(playbackHeaders['cookie'], startsWith('ttwid='));
        expect(playbackHeaders['cookie'], isNot(contains('sessionid')));
      },
    );
  });

  group('DouyinSite.resolveCategoryInfo', () {
    test(
      'reads sibling partition_road_map Map and game_tag_info when sub title is empty',
      () {
        final container = {
          'partition_road_map': {
            'partition': {'id_str': '2', 'type': 1, 'title': '竞技游戏'},
            'sub_partition': {
              'partition': {'id_str': '1010235', 'type': 1, 'title': ''},
            },
          },
        };
        final room = {
          'id_str': '760000000000',
          'game_data': {
            'game_tag_info': {
              'is_game': 1,
              'game_tag_id': 1010235,
              'game_tag_name': '王者万象棋',
            },
          },
        };

        final info = DouyinSite.resolveCategoryInfo(room, container: container);
        expect(info['categoryId'], '1010235,1');
        expect(info['categoryName'], '王者万象棋');
        expect(info['categoryParentId'], '2,1');
        expect(info['categoryParentName'], '竞技游戏');
        expect(info['categoryPic'], isNull);
      },
    );

    test(
      'uses game_tag_info under top partition when sub_partition is absent',
      () {
        final container = {
          'partition_road_map': {
            'partition': {'id_str': '2', 'type': 1, 'title': '竞技游戏'},
          },
        };
        final room = {
          'game_data': {
            'game_tag_info': {
              'is_game': 1,
              'game_tag_id': 1010235,
              'game_tag_name': '王者万象棋',
            },
          },
        };

        final info = DouyinSite.resolveCategoryInfo(room, container: container);
        expect(info['categoryId'], '1010235,1');
        expect(info['categoryName'], '王者万象棋');
        expect(info['categoryParentId'], '2,1');
        expect(info['categoryParentName'], '竞技游戏');
        expect(info['categoryPic'], isNull);
      },
    );

    test(
      'keeps top partition without duplicating parent on non-game rooms',
      () {
        final container = {
          'partition_road_map': {
            'partition': {'id_str': '1', 'type': 1, 'title': '娱乐'},
          },
        };
        final room = {
          'game_data': {
            'game_tag_info': {
              'is_game': 0,
              'game_tag_id': 0,
              'game_tag_name': '',
            },
          },
        };

        final info = DouyinSite.resolveCategoryInfo(room, container: container);
        expect(info['categoryId'], '1,1');
        expect(info['categoryName'], '娱乐');
        expect(info['categoryParentId'], isNull);
        expect(info['categoryParentName'], isNull);
      },
    );

    test(
      'falls back to SceneTags.douyin_game_tag inside stream_data for reflow rooms',
      () {
        final room = {
          'stream_url': {
            'live_core_sdk_data': {
              'pull_data': {
                'stream_data':
                    '{"common":{"common_trace":"{\\"SceneTags\\":{\\"douyin_game_tag\\":\\"1010235\\"}}"}}',
              },
            },
          },
        };

        final info = DouyinSite.resolveCategoryInfo(room);
        expect(info['categoryId'], '1010235,1');
        expect(info['categoryName'], isNull);
      },
    );
  });

  group('DouyinSite.resolveRoomEnterCookie', () {
    test('falls back to anonymous ttwid when custom cookie is empty', () {
      expect(
        DouyinSite.resolveRoomEnterCookie('', 'ttwid=anon'),
        'ttwid=anon',
      );
      expect(
        DouyinSite.resolveRoomEnterCookie('   ', 'ttwid=anon'),
        'ttwid=anon',
      );
    });

    test('keeps the full cookie when it carries ttwid', () {
      expect(
        DouyinSite.resolveRoomEnterCookie(
          'sessionid=s1; ttwid=t1; odin_tt=o1',
          'ttwid=anon',
        ),
        'sessionid=s1; ttwid=t1; odin_tt=o1',
      );
    });

    test('strips a copied "Cookie:" header prefix', () {
      expect(
        DouyinSite.resolveRoomEnterCookie(
          'Cookie: sessionid=s1; ttwid=t1',
          'ttwid=anon',
        ),
        'sessionid=s1; ttwid=t1',
      );
    });

    test('appends anonymous ttwid when custom cookie lacks it', () {
      expect(
        DouyinSite.resolveRoomEnterCookie('sessionid=s1', 'ttwid=anon'),
        'sessionid=s1; ttwid=anon',
      );
    });

    test('wraps a bare ttwid value', () {
      expect(
        DouyinSite.resolveRoomEnterCookie('bare-value', 'ttwid=anon'),
        'ttwid=bare-value',
      );
    });
  });

  group('DouyinSite.getPlayQualites 虚标画质过滤', () {
    LiveRoomDetail buildDetail(Map<String, dynamic> streamUrl) {
      return LiveRoomDetail(
        roomId: '416144012050',
        title: 'test',
        cover: '',
        userName: 'anchor',
        userAvatar: '',
        online: 0,
        status: true,
        url: '',
        data: streamUrl,
      );
    }

    /// 构造 stream_url：qualities 列表 + 各 sdk_key 直链
    /// [tierUrls] sdk_key → (名称, level, flv直链)
    Map<String, dynamic> buildStreamUrl(
      List<Map<String, dynamic>> qualities,
      Map<String, String> flvUrls,
    ) {
      final streamData = {
        "common": {"aa": 1},
        "data": flvUrls.map(
          (sdkKey, flv) => MapEntry(
            sdkKey,
            {
              "main": {
                "flv": flv,
                "hls": flv.replaceFirst('.flv', '/index.m3u8'),
              },
            },
          ),
        ),
      };
      return {
        "live_core_sdk_data": {
          "pull_data": {
            "options": {"qualities": qualities},
            "stream_data": json.encode(streamData),
          },
        },
      };
    }

    String flvUrl(String tier) {
      return 'https://pull-x2.example.com/thirdgame/stream-1_$tier.flv'
          '?expire=1&sign=abc&unique_id=stream-1_778_flv_$tier';
    }

    test('drops the fake top tier when it points to a lower tier stream',
        () async {
      // 还原 2026-11 游客态响应：origin（蓝光/原画）直链实际是 hd 流
      final detail = buildDetail(
        buildStreamUrl([
          {"name": "标清", "level": 1, "sdk_key": "ld"},
          {"name": "超清", "level": 3, "sdk_key": "hd"},
          {"name": "蓝光", "level": 4, "sdk_key": "origin"},
        ], {
          "ld": flvUrl("ld"),
          "hd": flvUrl("hd"),
          "origin": flvUrl("hd"),
        }),
      );

      final list = await DouyinSite().getPlayQualites(detail: detail);
      expect(list.map((q) => q.quality), ['超清', '标清']);
    });

    test('keeps the top tier when it is a genuinely distinct stream',
        () async {
      // 登录态：origin 直链是独立的 or4 流
      final detail = buildDetail(
        buildStreamUrl([
          {"name": "标清", "level": 1, "sdk_key": "ld"},
          {"name": "超清", "level": 3, "sdk_key": "hd"},
          {"name": "蓝光", "level": 4, "sdk_key": "origin"},
        ], {
          "ld": flvUrl("ld"),
          "hd": flvUrl("hd"),
          "origin": flvUrl("or4"),
        }),
      );

      final list = await DouyinSite().getPlayQualites(detail: detail);
      expect(list.map((q) => q.quality), ['蓝光', '超清', '标清']);
      expect(list.first.data.first, contains('or4'));
    });

    test('name-agnostic: drops fake 原画 even when 蓝光 is real', () async {
      // 部分房间游客态拿到 原画(level5,假) + 蓝光(level4,真) 双档
      final detail = buildDetail(
        buildStreamUrl([
          {"name": "标清", "level": 1, "sdk_key": "ld"},
          {"name": "超清", "level": 3, "sdk_key": "hd"},
          {"name": "蓝光", "level": 4, "sdk_key": "uhd"},
          {"name": "原画", "level": 5, "sdk_key": "origin"},
        ], {
          "ld": flvUrl("ld"),
          "hd": flvUrl("hd"),
          "uhd": flvUrl("uhd"),
          "origin": flvUrl("hd"),
        }),
      );

      final list = await DouyinSite().getPlayQualites(detail: detail);
      expect(list.map((q) => q.quality), ['蓝光', '超清', '标清']);
    });
  });
}
