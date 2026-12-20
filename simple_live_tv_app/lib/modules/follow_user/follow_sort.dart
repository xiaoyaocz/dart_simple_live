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

List<FollowUser> sortFollowUsers(
  Iterable<FollowUser> source, {
  required FollowSortType type,
  required bool descending,
  String Function(String siteId)? siteName,
  DateTime? Function(String followId)? lastWatchedAt,
}) {
  final items = source.toList();
  items.sort(
    (a, b) => compareFollowUsers(
      a,
      b,
      type: type,
      descending: descending,
      siteName: siteName,
      lastWatchedAt: lastWatchedAt,
    ),
  );
  return items;
}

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
  if (aTime == null || bTime == null) {
    if (aTime == null && bTime == null) {
      return 0;
    }
    return aTime == null ? 1 : -1;
  }
  final result = aTime.compareTo(bTime);
  return descending ? -result : result;
}
