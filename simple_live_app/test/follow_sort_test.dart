import 'package:flutter_test/flutter_test.dart';
import 'package:simple_live_app/models/db/follow_user.dart';
import 'package:simple_live_app/modules/follow_user/follow_sort.dart';

FollowUser buildFollow(
  String id, {
  String userName = "",
  String siteId = "bilibili",
  DateTime? addTime,
  bool special = false,
  int liveStatus = 1,
}) {
  final user = FollowUser(
    id: id,
    roomId: id,
    siteId: siteId,
    userName: userName.isEmpty ? id : userName,
    face: "",
    addTime: addTime ?? DateTime(2026, 12, 20),
    isSpecialFollow: special,
  );
  user.liveStatus.value = liveStatus;
  return user;
}

void main() {
  test("综合排序优先特别关注直播，再按关注时间", () {
    final normalLiving = buildFollow(
      "normal_live",
      liveStatus: 2,
      addTime: DateTime(2026, 12, 20),
    );
    final specialOffline = buildFollow(
      "special_offline",
      special: true,
      liveStatus: 1,
      addTime: DateTime(2026, 12, 19),
    );
    final specialLivingOld = buildFollow(
      "special_live_old",
      special: true,
      liveStatus: 2,
      addTime: DateTime(2026, 12, 18),
    );
    final specialLivingNew = buildFollow(
      "special_live_new",
      special: true,
      liveStatus: 2,
      addTime: DateTime(2026, 12, 20),
    );

    final result = sortFollowUsers(
      [normalLiving, specialOffline, specialLivingOld, specialLivingNew],
      type: FollowSortType.smart,
      descending: true,
    );

    expect(result.map((e) => e.id).toList(), [
      "special_live_new",
      "special_live_old",
      "special_offline",
      "normal_live",
    ]);
  });

  test("关注时间支持从新到旧", () {
    final old = buildFollow("old", addTime: DateTime(2026, 12, 1));
    final latest = buildFollow("new", addTime: DateTime(2026, 12, 20));

    final result = sortFollowUsers(
      [old, latest],
      type: FollowSortType.addTime,
      descending: true,
    );

    expect(result.map((e) => e.id), ["new", "old"]);
  });

  test("主播名按拼音排序", () {
    final douyin = buildFollow("dy", userName: "抖音主播");
    final kuaishou = buildFollow("ks", userName: "快手主播");
    final bili = buildFollow("bili", userName: "B站主播");

    final result = sortFollowUsers(
      [douyin, kuaishou, bili],
      type: FollowSortType.userName,
      descending: false,
    );

    expect(result.map((e) => e.id), ["bili", "dy", "ks"]);
  });

  test("最近观看按观看时间排序且无记录垫底", () {
    final watchedOld = buildFollow("old");
    final watchedNew = buildFollow("new");
    final never = buildFollow("never");
    final times = {
      "old": DateTime(2026, 12, 10),
      "new": DateTime(2026, 12, 20),
    };

    final result = sortFollowUsers(
      [watchedOld, never, watchedNew],
      type: FollowSortType.lastWatched,
      descending: true,
      lastWatchedAt: (id) => times[id],
    );

    expect(result.map((e) => e.id), ["new", "old", "never"]);
  });

  test("异常存储值回退综合排序", () {
    expect(
      followSortTypeFromStorage("bad"),
      FollowSortType.smart,
    );
  });

  test("一万条关注按主播名称排序耗时可控", () {
    final base = DateTime(2026, 12, 20);
    final items = List.generate(
      10000,
      (i) => buildFollow(
        "u$i",
        userName: "测试主播${i % 1000}号$i",
        addTime: base.add(Duration(seconds: i)),
        liveStatus: i % 3,
      ),
    );

    final watch = Stopwatch()..start();
    final result = sortFollowUsers(
      items,
      type: FollowSortType.userName,
      descending: false,
    );
    watch.stop();

    expect(result.length, 10000);
    expect(result.map((e) => e.id).toSet().length, 10000);

    final secondWatch = Stopwatch()..start();
    final secondResult = sortFollowUsers(
      items,
      type: FollowSortType.site,
      descending: false,
      siteName: (_) => "哔哩哔哩",
    );
    secondWatch.stop();
    expect(secondResult.length, 10000);
    expect(watch.elapsedMilliseconds, lessThan(5000));
    expect(secondWatch.elapsedMilliseconds, lessThan(2000));
  });
}
