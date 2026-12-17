import 'package:simple_live_tv_app/models/db/history.dart';

bool historyMatchesKeyword(
  History item,
  String keyword, {
  String siteName = '',
}) {
  final kw = keyword.trim().toLowerCase();
  if (kw.isEmpty) {
    return true;
  }
  return item.userName.toLowerCase().contains(kw) ||
      item.roomId.toLowerCase().contains(kw) ||
      item.siteId.toLowerCase().contains(kw) ||
      siteName.toLowerCase().contains(kw);
}
