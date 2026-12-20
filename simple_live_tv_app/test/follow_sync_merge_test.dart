import 'package:flutter_test/flutter_test.dart';
import 'package:simple_live_tv_app/models/db/follow_user.dart';
import 'package:simple_live_tv_app/models/db/follow_user_tag.dart';
import 'package:simple_live_tv_app/services/follow_sync_merge.dart';

FollowUserTag tag(String id, String name, List<String> userIds) {
  return FollowUserTag(id: id, tag: name, userId: userIds);
}

void main() {
  test("优先读取完整标签名，旧 tag 字段作为兜底", () {
    expect(
      FollowSyncMerge.tagNamesFromFollowJson({
        "tag": "旧主标签",
        "tagNames": ["游戏", "剪辑", "游戏", "全部", ""],
      }),
      ["游戏", "剪辑"],
    );
    expect(
      FollowSyncMerge.tagNamesFromFollowJson({"tag": "颜值"}),
      ["颜值"],
    );
  });

  test("相同 ID 标签合并成员并使用新名称", () {
    final result = FollowSyncMerge.mergeTags(
      localTags: [
        tag("a", "旧名", ["u1", "u2"]),
      ],
      incomingTags: [
        tag("a", "新名", ["u2", "u3"]),
      ],
    );

    expect(result, hasLength(1));
    expect(result.single.tag, "新名");
    expect(result.single.userId.toSet(), {"u1", "u2", "u3"});
  });

  test("不同 ID 的同名标签自动归并", () {
    final result = FollowSyncMerge.mergeTags(
      localTags: [
        tag("local", "游戏", ["u1"]),
      ],
      incomingTags: [
        tag("remote", "游戏", ["u3"]),
      ],
    );

    expect(result, hasLength(1));
    expect(result.single.id, "local");
    expect(result.single.userId.toSet(), {"u1", "u3"});
  });

  test("构造同步 JSON 时附带标签名", () {
    final user = FollowUser(
      id: "bili_1",
      roomId: "1",
      siteId: "bilibili",
      userName: "主播",
      face: "",
      addTime: DateTime(2026, 12, 20),
      tag: "游戏",
    );
    final json = FollowSyncMerge.followToSyncJson(user, {
      "bili_1": ["游戏", "剪辑"],
    });

    expect(json["tagNames"], ["游戏", "剪辑"]);
  });
}
