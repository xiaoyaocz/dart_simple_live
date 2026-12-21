import 'package:simple_live_app/models/db/follow_user.dart';
import 'package:simple_live_app/models/db/follow_user_tag.dart';

/// 关注与标签的多对多关系工具。
///
/// 现有存储中 [FollowUserTag.userId] 就是关系表；[FollowUser.tag] 仅保留为
/// 主标签名称，用于旧界面、导出和同步兼容，不能再作为唯一关系来源。
class FollowTagMembership {
  static const String defaultTagName = "全部";

  static bool isMember(FollowUserTag tag, String followId) {
    return tag.userId.contains(followId);
  }

  static List<FollowUserTag> tagsOf(
    String followId,
    Iterable<FollowUserTag> tags,
  ) {
    return tags.where((tag) => tag.userId.contains(followId)).toList();
  }

  /// 按标签栏顺序取第一个标签作为旧字段 [FollowUser.tag] 的展示值。
  static String primaryTagName(
    String followId,
    Iterable<FollowUserTag> tags,
  ) {
    for (final tag in tags) {
      if (tag.userId.contains(followId)) {
        return tag.tag;
      }
    }
    return defaultTagName;
  }

  /// 将一批关注在所有真实标签中的成员关系替换为 [targetTagIds]。
  ///
  /// 返回成员列表发生变化的标签 ID。
  static Set<String> replaceTagIds({
    required Iterable<FollowUserTag> tags,
    required Set<String> followIds,
    required Set<String> targetTagIds,
  }) {
    if (followIds.isEmpty) {
      return <String>{};
    }
    final changedTagIds = <String>{};
    for (final tag in tags) {
      final before = tag.userId.toSet();
      if (targetTagIds.contains(tag.id)) {
        final existing = tag.userId.toSet();
        for (final id in followIds) {
          if (existing.add(id)) {
            tag.userId.add(id);
          }
        }
      } else {
        tag.userId.removeWhere(followIds.contains);
      }
      final after = tag.userId.toSet();
      if (!_sameSet(before, after)) {
        changedTagIds.add(tag.id);
      }
    }
    return changedTagIds;
  }

  /// 增量加入一个标签，不影响该关注已有的其他标签。
  static bool addToTag({
    required FollowUserTag tag,
    required Iterable<String> followIds,
  }) {
    final existing = tag.userId.toSet();
    var changed = false;
    for (final id in followIds) {
      if (existing.add(id)) {
        tag.userId.add(id);
        changed = true;
      }
    }
    return changed;
  }

  /// 构建 followId 到主标签名的索引，按标签顺序取第一个命中。
  static Map<String, String> primaryTagNameIndex(
    Iterable<FollowUserTag> tags,
  ) {
    final result = <String, String>{};
    for (final tag in tags) {
      for (final id in tag.userId) {
        result.putIfAbsent(id, () => tag.tag);
      }
    }
    return result;
  }

  /// 从一个标签移除，不影响该关注已有的其他标签。
  static bool removeFromTag({
    required FollowUserTag tag,
    required Iterable<String> followIds,
  }) {
    final idSet = followIds.toSet();
    final before = tag.userId.length;
    tag.userId.removeWhere(idSet.contains);
    return before != tag.userId.length;
  }

  /// 根据标签关系回写旧的单标签展示字段。
  static void syncPrimaryTagName(
    FollowUser follow,
    Iterable<FollowUserTag> tags,
  ) {
    follow.tag = primaryTagName(follow.id, tags);
  }

  static void syncPrimaryTagNames(
    Iterable<FollowUser> follows,
    Iterable<FollowUserTag> tags,
  ) {
    final index = primaryTagNameIndex(tags);
    for (final follow in follows) {
      follow.tag = index[follow.id] ?? defaultTagName;
    }
  }

  static bool _sameSet(Set<String> a, Set<String> b) {
    if (a.length != b.length) {
      return false;
    }
    return a.containsAll(b);
  }
}
