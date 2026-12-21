import 'package:simple_live_tv_app/app/utils/text_sort.dart';
import 'package:simple_live_tv_app/models/db/follow_user.dart';

enum FollowSortType {
  smart,
  addTime,
  userName,
  site,
  liveStatus,
  lastWatched,
}

extension FollowSortTypeX on FollowSortType {
  String get label {
    switch (this) {
      case FollowSortType.smart:
        return "综合排序";
      case FollowSortType.addTime:
        return "关注时间";
      case FollowSortType.userName:
        return "主播名称";
      case FollowSortType.site:
        return "平台";
      case FollowSortType.liveStatus:
        return "直播状态";
      case FollowSortType.lastWatched:
        return "最近观看";
    }
  }

  bool get defaultDescending {
    switch (this) {
      case FollowSortType.smart:
      case FollowSortType.addTime:
      case FollowSortType.lastWatched:
        return true;
      case FollowSortType.userName:
      case FollowSortType.site:
      case FollowSortType.liveStatus:
        return false;
    }
  }
}

FollowSortType followSortTypeFromStorage(String? value) {
  return FollowSortType.values.firstWhere(
    (item) => item.name == value,
    orElse: () => FollowSortType.smart,
  );
}

class _FollowSortEntry {
  final FollowUser item;
  final String userNameKey;
  final String siteNameKey;
  final DateTime? lastWatchedAt;

  const _FollowSortEntry(
    this.item, {
    this.userNameKey = "",
    this.siteNameKey = "",
    this.lastWatchedAt,
  });
}

List<FollowUser> sortFollowUsers(
  Iterable<FollowUser> source, {
  required FollowSortType type,
  required bool descending,
  String Function(String siteId)? siteName,
  DateTime? Function(String followId)? lastWatchedAt,
}) {
  final items = source.toList();
  if (items.length < 2 || type == FollowSortType.smart) {
    items.sort(_compareSmart);
    return items;
  }

  // 排序键只计算一次，避免在比较器中重复做拼音转换。
  final entries = items.map((item) {
    final needUserKey =
        type == FollowSortType.userName || type == FollowSortType.site;
    final needSiteKey = type == FollowSortType.site;
    return _FollowSortEntry(
      item,
      userNameKey: needUserKey ? textSortKey(item.userName) : "",
      siteNameKey: needSiteKey
          ? textSortKey(siteName?.call(item.siteId) ?? item.siteId)
          : "",
      lastWatchedAt: type == FollowSortType.lastWatched
          ? lastWatchedAt?.call(item.id)
          : null,
    );
  }).toList();

  entries.sort(
    (a, b) => _compareEntry(a, b, type: type, descending: descending),
  );
  return entries.map((entry) => entry.item).toList();
}

int _compareEntry(
  _FollowSortEntry a,
  _FollowSortEntry b, {
  required FollowSortType type,
  required bool descending,
}) {
  var result = 0;
  switch (type) {
    case FollowSortType.addTime:
      result = a.item.addTime.compareTo(b.item.addTime);
      break;
    case FollowSortType.userName:
      result = a.userNameKey.compareTo(b.userNameKey);
      break;
    case FollowSortType.site:
      result = a.siteNameKey.compareTo(b.siteNameKey);
      if (result == 0) {
        result = a.userNameKey.compareTo(b.userNameKey);
      }
      break;
    case FollowSortType.liveStatus:
      result = _liveBucket(a.item).compareTo(_liveBucket(b.item));
      if (result == 0) {
        result = _compareSmart(a.item, b.item);
      }
      break;
    case FollowSortType.lastWatched:
      result = _compareLastWatchedEntry(
        a.lastWatchedAt,
        b.lastWatchedAt,
        descending: descending,
      );
      break;
    case FollowSortType.smart:
      break;
  }

  if (type != FollowSortType.lastWatched && descending) {
    result = -result;
  }
  if (result == 0 && type != FollowSortType.addTime) {
    result = b.item.addTime.compareTo(a.item.addTime);
  }
  if (result == 0) {
    result = a.item.id.compareTo(b.item.id);
  }
  return result;
}

/// 单次比较入口，保留给旧调用方；批量排序请用 [sortFollowUsers]。
int compareFollowUsers(
  FollowUser a,
  FollowUser b, {
  required FollowSortType type,
  required bool descending,
  String Function(String siteId)? siteName,
  DateTime? Function(String followId)? lastWatchedAt,
}) {
  if (type == FollowSortType.smart) {
    return _compareSmart(a, b);
  }

  var result = 0;
  switch (type) {
    case FollowSortType.addTime:
      result = a.addTime.compareTo(b.addTime);
      break;
    case FollowSortType.userName:
      result = textSortKey(a.userName).compareTo(textSortKey(b.userName));
      break;
    case FollowSortType.site:
      final aName = siteName?.call(a.siteId) ?? a.siteId;
      final bName = siteName?.call(b.siteId) ?? b.siteId;
      result = textSortKey(aName).compareTo(textSortKey(bName));
      if (result == 0) {
        result = textSortKey(a.userName).compareTo(textSortKey(b.userName));
      }
      break;
    case FollowSortType.liveStatus:
      result = _liveBucket(a).compareTo(_liveBucket(b));
      if (result == 0) {
        result = _compareSmart(a, b);
      }
      break;
    case FollowSortType.lastWatched:
      result = _compareLastWatched(
        a,
        b,
        descending: descending,
        lastWatchedAt: lastWatchedAt,
      );
      break;
    case FollowSortType.smart:
      break;
  }

  if (type != FollowSortType.lastWatched && descending) {
    result = -result;
  }
  if (result == 0 && type != FollowSortType.addTime) {
    result = b.addTime.compareTo(a.addTime);
  }
  if (result == 0) {
    result = a.id.compareTo(b.id);
  }
  return result;
}

int _compareSmart(FollowUser a, FollowUser b) {
  final bucketCompare = _smartBucket(a).compareTo(_smartBucket(b));
  if (bucketCompare != 0) {
    return bucketCompare;
  }
  final timeCompare = b.addTime.compareTo(a.addTime);
  if (timeCompare != 0) {
    return timeCompare;
  }
  return a.id.compareTo(b.id);
}

int _smartBucket(FollowUser item) {
  final living = item.liveStatus.value == 2;
  if (item.isSpecialFollow) {
    return living ? 0 : 1;
  }
  return living ? 2 : 3;
}

int _liveBucket(FollowUser item) {
  if (item.liveStatus.value == 2) {
    return 0;
  }
  if (item.liveStatus.value == 0) {
    return 1;
  }
  return 2;
}

int _compareLastWatched(
  FollowUser a,
  FollowUser b, {
  required bool descending,
  DateTime? Function(String followId)? lastWatchedAt,
}) {
  final aTime = lastWatchedAt?.call(a.id);
  final bTime = lastWatchedAt?.call(b.id);
  return _compareLastWatchedEntry(aTime, bTime, descending: descending);
}

int _compareLastWatchedEntry(
  DateTime? aTime,
  DateTime? bTime, {
  required bool descending,
}) {
  if (aTime == null || bTime == null) {
    if (aTime == null && bTime == null) {
      return 0;
    }
    return aTime == null ? 1 : -1;
  }
  final result = aTime.compareTo(bTime);
  return descending ? -result : result;
}
