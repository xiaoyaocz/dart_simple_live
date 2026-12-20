import 'package:flutter_test/flutter_test.dart';
import 'package:simple_live_tv_app/models/db/history.dart';
import 'package:simple_live_tv_app/modules/history/history_sort.dart';

History buildHistory({
  required String id,
  required String userName,
  required String siteId,
  required DateTime updateTime,
}) {
  return History(
    id: id,
    roomId: id,
    siteId: siteId,
    userName: userName,
    face: "",
    updateTime: updateTime,
  );
}

void main() {
  final items = [
    buildHistory(
      id: "bili_1",
      userName: "B站主播",
      siteId: "bilibili",
      updateTime: DateTime(2026, 12, 18),
    ),
    buildHistory(
      id: "ks_1",
      userName: "快手主播",
      siteId: "kuaishou",
      updateTime: DateTime(2026, 12, 20),
    ),
    buildHistory(
      id: "dy_1",
      userName: "抖音主播",
      siteId: "douyin",
      updateTime: DateTime(2026, 12, 19),
    ),
  ];

  test("按观看时间降序排列", () {
    final result = sortHistories(
      items,
      type: HistorySortType.updateTime,
      descending: true,
    );
    expect(result.map((e) => e.id).toList(), ["ks_1", "dy_1", "bili_1"]);
  });

  test("按主播名称升序排列", () {
    final result = sortHistories(
      items,
      type: HistorySortType.userName,
      descending: false,
    );
    expect(result.map((e) => e.userName).toList(), [
      "B站主播",
      "抖音主播",
      "快手主播",
    ]);
  });

  test("按平台展示名排序", () {
    final result = sortHistories(
      items,
      type: HistorySortType.site,
      descending: false,
      siteName: (siteId) {
        switch (siteId) {
          case "bilibili":
            return "哔哩哔哩";
          case "kuaishou":
            return "快手";
          case "douyin":
            return "抖音";
          default:
            return siteId;
        }
      },
    );
    expect(result.map((e) => e.siteId).toList(), [
      "bilibili",
      "douyin",
      "kuaishou",
    ]);
  });

  test("异常存储值回退到观看时间排序", () {
    expect(
      historySortTypeFromStorage("not_exists"),
      HistorySortType.updateTime,
    );
  });
}
