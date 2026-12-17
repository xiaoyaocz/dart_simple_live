import 'package:flutter_test/flutter_test.dart';
import 'package:simple_live_tv_app/models/db/history.dart';
import 'package:simple_live_tv_app/modules/history/history_filter.dart';

History buildHistory() {
  return History(
    id: "huya_1",
    roomId: "1",
    siteId: "huya",
    userName: "测试主播",
    face: "",
    updateTime: DateTime(2026, 12, 17),
  );
}

void main() {
  test("观看记录支持主播名、房间号和平台搜索", () {
    final item = buildHistory();
    expect(historyMatchesKeyword(item, "测试"), isTrue);
    expect(historyMatchesKeyword(item, "1"), isTrue);
    expect(historyMatchesKeyword(item, "虎牙", siteName: "虎牙直播"), isTrue);
    expect(historyMatchesKeyword(item, "不存在"), isFalse);
  });
}
