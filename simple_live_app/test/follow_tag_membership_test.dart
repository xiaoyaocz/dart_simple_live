import 'package:flutter_test/flutter_test.dart';
import 'package:simple_live_app/models/db/follow_user.dart';
import 'package:simple_live_app/models/db/follow_user_tag.dart';
import 'package:simple_live_app/modules/follow_user/follow_tag_membership.dart';

FollowUser buildFollow(String id, {String tag = "全部"}) {
  return FollowUser(
    id: id,
    roomId: id,
    siteId: "bilibili",
    userName: id,
    face: "",
    addTime: DateTime(2026, 12, 20),
    tag: tag,
  );
}

void main() {
  test("批量替换标签时保留多标签关系并回写主标签", () {
    final a = FollowUserTag(id: "a", tag: "游戏", userId: ["u1", "u3"]);
    final b = FollowUserTag(id: "b", tag: "颜值", userId: ["u1"]);
    final tags = [a, b];

    final changed = FollowTagMembership.replaceTagIds(
      tags: tags,
      followIds: {"u1", "u2"},
      targetTagIds: {"b"},
    );

    expect(changed, {"a", "b"});
    expect(a.userId, ["u3"]);
    expect(b.userId, ["u1", "u2"]);

    final u1 = buildFollow("u1", tag: "游戏");
    final u2 = buildFollow("u2");
    FollowTagMembership.syncPrimaryTagNames([u1, u2], tags);
    expect(u1.tag, "颜值");
    expect(u2.tag, "颜值");
  });

  test("增量加入标签不覆盖其他标签", () {
    final a = FollowUserTag(id: "a", tag: "游戏", userId: ["u1"]);
    final b = FollowUserTag(id: "b", tag: "剪辑", userId: []);

    final changed = FollowTagMembership.addToTag(
      tag: b,
      followIds: ["u1"],
    );

    expect(changed, isTrue);
    expect(a.userId, ["u1"]);
    expect(b.userId, ["u1"]);
    expect(
      FollowTagMembership.primaryTagName("u1", [a, b]),
      "游戏",
    );
  });

  test("从单个标签移除后回退到剩余的第一个标签", () {
    final a = FollowUserTag(id: "a", tag: "游戏", userId: ["u1"]);
    final b = FollowUserTag(id: "b", tag: "剪辑", userId: ["u1"]);

    FollowTagMembership.removeFromTag(tag: a, followIds: ["u1"]);
    final follow = buildFollow("u1", tag: "游戏");
    FollowTagMembership.syncPrimaryTagName(follow, [a, b]);

    expect(a.userId, isEmpty);
    expect(follow.tag, "剪辑");
  });

  test("清空全部标签时主标签回到全部", () {
    final a = FollowUserTag(id: "a", tag: "游戏", userId: ["u1"]);

    FollowTagMembership.replaceTagIds(
      tags: [a],
      followIds: {"u1"},
      targetTagIds: {},
    );
    final follow = buildFollow("u1", tag: "游戏");
    FollowTagMembership.syncPrimaryTagName(follow, [a]);

    expect(a.userId, isEmpty);
    expect(follow.tag, "全部");
  });

  test("一万条成员批量改标签与主标签索引耗时可控", () {
    final followIds = <String>{
      for (var i = 0; i < 10000; i++) "u$i",
    };
    final a = FollowUserTag(
      id: "a",
      tag: "游戏",
      userId: List<String>.from(followIds),
    );
    final b = FollowUserTag(id: "b", tag: "颜值", userId: []);
    final c = FollowUserTag(id: "c", tag: "剪辑", userId: []);

    final watch = Stopwatch()..start();
    final changed = FollowTagMembership.replaceTagIds(
      tags: [a, b, c],
      followIds: followIds,
      targetTagIds: {"b", "c"},
    );
    final index = FollowTagMembership.primaryTagNameIndex([a, b, c]);
    watch.stop();

    expect(changed, {"a", "b", "c"});
    expect(a.userId, isEmpty);
    expect(b.userId.length, 10000);
    expect(c.userId.length, 10000);
    expect(index.length, 10000);
    expect(index["u9999"], "颜值");
    expect(watch.elapsedMilliseconds, lessThan(5000));
  });
}
