import 'package:simple_live_tv_app/app/utils/text_sort.dart';
import 'package:simple_live_tv_app/models/db/history.dart';

enum HistorySortType {
  updateTime,
  userName,
  site,
}

extension HistorySortTypeX on HistorySortType {
  String get label {
    switch (this) {
      case HistorySortType.updateTime:
        return "观看时间";
      case HistorySortType.userName:
        return "主播名称";
      case HistorySortType.site:
        return "平台";
    }
  }
}

HistorySortType historySortTypeFromStorage(String? value) {
  return HistorySortType.values.firstWhere(
    (item) => item.name == value,
    orElse: () => HistorySortType.updateTime,
  );
}

class _HistorySortEntry {
  final History item;
  final String userNameKey;
  final String siteNameKey;

  const _HistorySortEntry(
    this.item, {
    this.userNameKey = "",
    this.siteNameKey = "",
  });
}

List<History> sortHistories(
  Iterable<History> source, {
  required HistorySortType type,
  required bool descending,
  String Function(String siteId)? siteName,
}) {
  final items = source.toList();
  if (items.length < 2) {
    return items;
  }

  // 排序键只计算一次，避免在比较器中重复做拼音转换。
  final entries = items.map((item) {
    return _HistorySortEntry(
      item,
      userNameKey:
          type == HistorySortType.updateTime ? "" : textSortKey(item.userName),
      siteNameKey: type == HistorySortType.site
          ? textSortKey(siteName?.call(item.siteId) ?? item.siteId)
          : "",
    );
  }).toList();

  entries.sort((a, b) {
    var result = 0;
    switch (type) {
      case HistorySortType.updateTime:
        result = a.item.updateTime.compareTo(b.item.updateTime);
        break;
      case HistorySortType.userName:
        result = a.userNameKey.compareTo(b.userNameKey);
        break;
      case HistorySortType.site:
        result = a.siteNameKey.compareTo(b.siteNameKey);
        if (result == 0) {
          result = a.userNameKey.compareTo(b.userNameKey);
        }
        break;
    }
    if (result == 0) {
      result = b.item.updateTime.compareTo(a.item.updateTime);
    }
    if (result == 0) {
      result = a.item.id.compareTo(b.item.id);
    }
    return descending ? -result : result;
  });
  return entries.map((entry) => entry.item).toList();
}
