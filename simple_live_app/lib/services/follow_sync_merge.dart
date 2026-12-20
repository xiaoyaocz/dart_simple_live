import 'package:simple_live_app/models/db/follow_user.dart';
import 'package:simple_live_app/models/db/follow_user_tag.dart';

/// 关注多标签在备份、局域网和远程同步中的传输、合并工具。
///
/// 这里不新增持久化字段：[FollowUser.tag] 仍是主标签兼容字段，
/// 多对多关系仍以 [FollowUserTag.userId] 为准。`tagNames` 只作为同步载荷里的
/// 可选冗余字段，旧版本会忽略它。
class FollowSyncMerge {
  static const String defaultTagName = "全部";

  static String normalizeTagName(String name) {
    final value = name.trim();
    return value.isEmpty ? defaultTagName : value;
  }

  static bool isRealTagName(String name) {
    final value = name.trim();
    return value.isNotEmpty && value != defaultTagName;
  }

  /// 从关注 JSON 中提取完整标签名集合。
  ///
  /// 新载荷优先读取 `tagNames` / `tags`；旧备份只有字符串 `tag`。
  static List<String> tagNamesFromFollowJson(Map<String, dynamic> json) {
    final result = <String>[];
    final seen = <String>{};

    void addName(dynamic raw) {
      var name = "";
      if (raw is Map) {
        name = (raw["tag"] ?? raw["name"] ?? raw["title"])?.toString() ?? "";
      } else if (raw != null) {
        name = raw.toString();
      }
      name = name.trim();
      if (isRealTagName(name) && seen.add(name)) {
        result.add(name);
      }
    }

    final rawList = json["tagNames"] ?? json["tags"];
    if (rawList is List) {
      rawList.forEach(addName);
    }
    if (result.isEmpty) {
      addName(json["tag"]);
    }
    return result;
  }

  /// 非覆盖导入时按标签 ID 和标签名合并实体，成员关系取并集。
  static List<FollowUserTag> mergeTags({
    required Iterable<FollowUserTag> localTags,
    required Iterable<FollowUserTag> incomingTags,
  }) {
    final byId = <String, FollowUserTag>{};
    for (final tag in localTags) {
      if (tag.id.isNotEmpty && tag.tag.trim().isNotEmpty) {
        byId[tag.id] = tag;
      }
    }

    for (final incoming in incomingTags) {
      if (incoming.id.isEmpty || incoming.tag.trim().isEmpty) {
        continue;
      }
      final current = byId[incoming.id];
      if (current == null) {
        byId[incoming.id] = incoming;
        continue;
      }
      current.userId = <String>{
        ...current.userId,
        ...incoming.userId,
      }.toList();
      if (incoming.tag.trim().isNotEmpty) {
        current.tag = incoming.tag.trim();
      }
    }

    // 不同 ID 的同名标签也合并，避免旧端或重新生成 ID 后出现重复标签。
    final byName = <String, FollowUserTag>{};
    for (final tag in byId.values) {
      final name = normalizeTagName(tag.tag);
      final canonical = byName[name];
      if (canonical == null) {
        tag.tag = name;
        byName[name] = tag;
        continue;
      }
      canonical.userId = <String>{
        ...canonical.userId,
        ...tag.userId,
      }.toList();
    }
    return byName.values.toList();
  }

  /// 构造发送给旧/新接收端的关注 JSON，附带完整标签名。
  static Map<String, dynamic> followToSyncJson(
    FollowUser user,
    Map<String, List<String>> tagNamesByUserId,
  ) {
    final json = user.toJson();
    final names = tagNamesByUserId[user.id];
    if (names != null && names.isNotEmpty) {
      json["tagNames"] = names;
    } else {
      json["tagNames"] = const [];
    }
    return json;
  }

  static Map<String, List<String>> buildTagNameIndex(
    Iterable<FollowUserTag> tags,
  ) {
    final result = <String, List<String>>{};
    for (final tag in tags) {
      if (!isRealTagName(tag.tag)) {
        continue;
      }
      for (final userId in tag.userId) {
        result.putIfAbsent(userId, () => <String>[]).add(tag.tag);
      }
    }
    return result;
  }
}
