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

List<History> sortHistories(
  Iterable<History> source, {
  required HistorySortType type,
  required bool descending,
  String Function(String siteId)? siteName,
}) {
  final items = source.toList();
  int compare(History a, History b) {
    var result = 0;
    switch (type) {
      case HistorySortType.updateTime:
        result = a.updateTime.compareTo(b.updateTime);
        break;
      case HistorySortType.userName:
        result = textSortKey(a.userName).compareTo(textSortKey(b.userName));
        break;
      case HistorySortType.site:
        final aName = siteName?.call(a.siteId) ?? a.siteId;
        final bName = siteName?.call(b.siteId) ?? b.siteId;
        result = textSortKey(aName).compareTo(textSortKey(bName));
        if (result == 0) {
          result = textSortKey(a.userName).compareTo(textSortKey(b.userName));
        }
        break;
    }
    if (result == 0) {
      result = b.updateTime.compareTo(a.updateTime);
    }
    if (result == 0) {
      result = a.id.compareTo(b.id);
    }
    return descending ? -result : result;
  }

  items.sort(compare);
  return items;
}
