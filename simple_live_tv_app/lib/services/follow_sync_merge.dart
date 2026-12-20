import 'package:simple_live_tv_app/models/db/follow_user.dart';
import 'package:simple_live_tv_app/models/db/follow_user_tag.dart';

/// 关注多标签在备份、局域网和 WebDAV 同步中的传输、合并工具。
///
/// 不新增持久化字段：[FollowUser.tag] 是主标签兼容字段，
/// 多对多关系以 [FollowUserTag.userId] 为准。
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

  static Map<String, dynamic> followToSyncJson(
    FollowUser user,
    Map<String, List<String>> tagNamesByUserId,
  ) {
    final json = user.toJson();
    final names = tagNamesByUserId[user.id];
    json["tagNames"] = names ?? const [];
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
