import 'package:flutter_test/flutter_test.dart';
import 'package:simple_live_app/models/db/history.dart';
import 'package:simple_live_app/modules/mine/history/history_filter.dart';

History buildHistory({
  String id = "bilibili_1",
  String roomId = "1",
  String siteId = "bilibili",
  String userName = "测试主播",
}) {
  return History(
    id: id,
    roomId: roomId,
    siteId: siteId,
    userName: userName,
    face: "",
    updateTime: DateTime(2026, 12, 17),
  );
}

void main() {
  test("按主播名匹配观看记录", () {
    final item = buildHistory(userName: "美食主播");
    expect(historyMatchesKeyword(item, "美食"), isTrue);
    expect(historyMatchesKeyword(item, "游戏"), isFalse);
  });

  test("按房间号和平台匹配观看记录", () {
    final item = buildHistory(roomId: "123456", siteId: "kuaishou");
    expect(historyMatchesKeyword(item, "123456"), isTrue);
    expect(historyMatchesKeyword(item, "快手", siteName: "快手直播"), isTrue);
    expect(historyMatchesKeyword(item, "kuaishou"), isTrue);
  });

  test("空关键词匹配全部记录", () {
    expect(historyMatchesKeyword(buildHistory(), "  "), isTrue);
  });
}
