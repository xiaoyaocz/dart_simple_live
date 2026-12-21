import 'package:lpinyin/lpinyin.dart';

final RegExp _whitespaceRegExp = RegExp(r"\s+");
const int _maxSortKeyCacheEntries = 20000;
final Map<String, String> _sortKeyCache = <String, String>{};

/// 中文按拼音、英文按小写字母生成排序键。
///
/// lpinyin 无法识别的字符保留原样，避免 emoji 或特殊符号导致排序中断。
/// 结果按原始文本缓存，避免排序比较器或重复筛选时反复转换拼音。
String textSortKey(String value) {
  final cached = _sortKeyCache[value];
  if (cached != null) {
    return cached;
  }
  final normalized = value.trim().toLowerCase();
  String key;
  if (normalized.isEmpty) {
    key = "";
  } else {
    final pinyin = PinyinHelper.getPinyinE(
      normalized,
      separator: "",
      defPinyin: "",
      format: PinyinFormat.WITHOUT_TONE,
    );
    key = pinyin.replaceAll(_whitespaceRegExp, "");
  }
  if (_sortKeyCache.length >= _maxSortKeyCacheEntries) {
    _sortKeyCache.clear();
  }
  _sortKeyCache[value] = key;
  return key;
}
