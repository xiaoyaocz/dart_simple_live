import 'package:simple_live_core/simple_live_core.dart';
import 'package:test/test.dart';

void main() {
  group('PlayerErrorClassifier', () {
    test('recognizes recoverable audio diagnostics', () {
      expect(
        PlayerErrorClassifier.isRecoverableAudioDiagnostic(
          'Error decoding audio.',
        ),
        isTrue,
      );
      expect(
        PlayerErrorClassifier.isRecoverableAudioDiagnostic(
          'Could not open/initialize audio device -> no sound.',
        ),
        isTrue,
      );
      expect(
        PlayerErrorClassifier.isRecoverableAudioDiagnostic('network timeout'),
        isFalse,
      );
    });
  });

  group('PlayerVolumePolicy', () {
    test(
      'keeps mobile internal volume at 100 and desktop persisted volume',
      () {
        expect(
          PlayerVolumePolicy.internalVolume(
            mobile: true,
            muted: false,
            persisted: 20,
          ),
          100,
        );
        expect(
          PlayerVolumePolicy.internalVolume(
            mobile: true,
            muted: true,
            persisted: 20,
          ),
          0,
        );
        expect(
          PlayerVolumePolicy.internalVolume(
            mobile: false,
            muted: false,
            persisted: 35,
          ),
          35,
        );
      },
    );
  });

  group('KuaishouSite.overviewLiveStreams', () {
    test('does not substitute category recommendations for a room search', () {
      final liveStreams = KuaishouSite.overviewLiveStreams({
        'list': [
          {
            'type': 'categories',
            'list': [
              {'categoryId': 'game', 'title': '节奏盒子'},
            ],
          },
          {
            'type': 'liveStreams',
            'list': [
              {
                'author': {'id': 'live-room'},
              },
            ],
          },
        ],
      });

      expect(liveStreams, hasLength(1));
      expect((liveStreams.single as Map)['author']['id'], 'live-room');
    });

    test('returns no rooms when the overview has categories only', () {
      expect(
        KuaishouSite.overviewLiveStreams({
          'list': [
            {
              'type': 'categories',
              'list': [
                {'categoryId': 'game', 'title': '节奏盒子'},
              ],
            },
          ],
        }),
        isEmpty,
      );
    });
  });

  group('KuaishouLiveLink', () {
    test('builds the public live-room URL used for sharing', () {
      expect(
        KuaishouLiveLink.publicRoomUri('abc_123')?.toString(),
        'https://live.kuaishou.com/u/abc_123',
      );
      expect(KuaishouLiveLink.publicRoomUri(''), isNull);
      expect(KuaishouLiveLink.publicRoomUri('中文房间'), isNull);
    });

    test('accepts official desktop and mobile live-room URLs', () {
      expect(
        KuaishouLiveLink.roomIdFromUri(
          Uri.parse('https://live.kuaishou.com/u/abc_123'),
        ),
        'abc_123',
      );
      expect(
        KuaishouLiveLink.roomIdFromUri(
          Uri.parse('https://live.m.chenzhongtech.com/fw/live/mobile-room-1'),
        ),
        'mobile-room-1',
      );
      expect(
        KuaishouLiveLink.roomIdFromUri(
          KuaishouLiveLink.parseHttpUrl('live.kuaishou.com/u/abc_123')!,
        ),
        'abc_123',
      );
    });

    test('rejects spoofed hosts and non-live paths', () {
      for (final url in [
        'https://live.kuaishou.com.evil.example/u/abc',
        'https://evil.live.kuaishou.com/u/abc',
        'https://live.kuaishou.com/profile/abc',
        'https://live.kuaishou.com/photo/abc',
        'ftp://live.kuaishou.com/u/abc',
      ]) {
        expect(KuaishouLiveLink.roomIdFromUri(Uri.parse(url)), isNull);
      }
    });
  });

  group('KuaishouSite.resolveRoomTitle', () {
    test('prefers the room caption over the author name', () {
      expect(
        KuaishouSite.resolveRoomTitle({
          'caption': '今晚冲榜',
          'author': {'name': '测试主播'},
          'gameInfo': {'name': '王者荣耀'},
        }),
        '今晚冲榜',
      );
    });

    test('falls back through stream, game, and author fields', () {
      expect(
        KuaishouSite.resolveRoomTitle({
          'liveStream': {'caption': '直播流标题'},
          'author': {'name': '测试主播'},
        }),
        '直播流标题',
      );
      expect(
        KuaishouSite.resolveRoomTitle({
          'gameInfo': {'name': '主机游戏'},
          'author': {'name': '测试主播'},
        }),
        '主机游戏',
      );
      expect(
        KuaishouSite.resolveRoomTitle({
          'author': {'name': '测试主播'},
        }),
        '测试主播',
      );
    });
  });

  group('KuaishouSite.resolveLiveStatus', () {
    test('accepts explicit live flags', () {
      expect(KuaishouSite.resolveLiveStatus({'isLiving': true}), isTrue);
      expect(KuaishouSite.resolveLiveStatus({'living': 1}), isTrue);
    });

    test('uses stream identity when play URLs are temporarily absent', () {
      expect(
        KuaishouSite.resolveLiveStatus({
          'isLiving': false,
          'liveStream': {'id': 'stream-id', 'playUrls': const {}},
        }),
        isTrue,
      );
    });

    test('does not mark an empty stream as live', () {
      expect(
        KuaishouSite.resolveLiveStatus({
          'isLiving': false,
          'liveStream': {'id': '', 'playUrls': const {}},
        }),
        isFalse,
      );
    });

    test('selects a live entry for the requested room from a playlist', () {
      final room = KuaishouSite.selectLiveRoomFromPlayList([
        {
          'author': {'id': 'target-room'},
          'isLiving': false,
          'liveStream': {'id': ''},
        },
        {
          'author': {'id': 'target-room'},
          'isLiving': false,
          'liveStream': {'id': 'active-stream'},
        },
        {
          'author': {'id': 'other-room'},
          'isLiving': true,
          'liveStream': {'id': 'other-stream'},
        },
      ], 'target-room');

      expect(room, isNotNull);
      expect((room!['liveStream'] as Map)['id'], 'active-stream');
    });
  });

  group('KuaishouSite.parseCount', () {
    test('parses plain numbers', () {
      expect(KuaishouSite.parseCount(1234), 1234);
      expect(KuaishouSite.parseCount('1234'), 1234);
      expect(KuaishouSite.parseCount('0'), 0);
      expect(KuaishouSite.parseCount(1.2), 1);
    });

    test('parses wan-suffixed formatted values', () {
      expect(KuaishouSite.parseCount('1万+'), 10000);
      expect(KuaishouSite.parseCount('1万'), 10000);
      expect(KuaishouSite.parseCount('1.5万'), 15000);
      expect(KuaishouSite.parseCount('1.2万+'), 12000);
      expect(KuaishouSite.parseCount('12.34万'), 123400);
    });

    test('parses comma-grouped values', () {
      expect(KuaishouSite.parseCount('1,234'), 1234);
      expect(KuaishouSite.parseCount('12,345,678'), 12345678);
    });

    test('returns -1 for unknown values', () {
      expect(KuaishouSite.parseCount(null), -1);
      expect(KuaishouSite.parseCount(''), -1);
      expect(KuaishouSite.parseCount('   '), -1);
      expect(KuaishouSite.parseCount('abc'), -1);
      expect(KuaishouSite.parseCount('万'), -1);
    });

    test('parseCardOnline clamps unknown values to zero', () {
      expect(KuaishouSite.parseCardOnline('1万+'), 10000);
      expect(KuaishouSite.parseCardOnline(null), 0);
      expect(KuaishouSite.parseCardOnline('abc'), 0);
    });
  });

  group('KuaishouSite.resolveRoomOnline', () {
    test('never reads the aggregated gameInfo.watchingCount', () {
      // 详情页只有 gameInfo.watchingCount（分区聚合值，如"1万+"）时
      // 必须返回 -1，不能把分区观看量当房间在线人数
      expect(
        KuaishouSite.resolveRoomOnline({
          'gameInfo': {'watchingCount': '1万+'},
        }),
        -1,
      );
    });

    test('prefers the liveStream watchingCount', () {
      expect(
        KuaishouSite.resolveRoomOnline({
          'watchingCount': 100,
          'liveStream': {'watchingCount': 652},
          'gameInfo': {'watchingCount': '1万+'},
        }),
        652,
      );
    });

    test('falls back to the room-level watchingCount', () {
      expect(
        KuaishouSite.resolveRoomOnline({
          'watchingCount': 652,
          'liveStream': {},
          'gameInfo': {'watchingCount': '1万+'},
        }),
        652,
      );
    });

    test('returns -1 when no room-level value exists', () {
      expect(
        KuaishouSite.resolveRoomOnline({
          'liveStream': {'watchingCount': null},
        }),
        -1,
      );
      expect(KuaishouSite.resolveRoomOnline({}), -1);
    });
  });

  group('KuaishouSite.isRiskControlRoom', () {
    test('detects the error type 22 verification page', () {
      expect(
        KuaishouSite.isRiskControlRoom({
          'errorType': {'type': 22, 'title': '访问校验'},
        }),
        isTrue,
      );
      expect(
        KuaishouSite.isRiskControlRoom({
          'errorType': {'type': 0},
        }),
        isFalse,
      );
      expect(KuaishouSite.isRiskControlRoom({}), isFalse);
    });
  });
}
