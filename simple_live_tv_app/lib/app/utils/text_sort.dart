import 'package:lpinyin/lpinyin.dart';

/// 中文按拼音、英文按小写字母生成排序键。
String textSortKey(String value) {
  final normalized = value.trim().toLowerCase();
  if (normalized.isEmpty) {
    return "";
  }
  final pinyin = PinyinHelper.getPinyinE(
    normalized,
    separator: "",
    defPinyin: "",
    format: PinyinFormat.WITHOUT_TONE,
  );
  return pinyin.replaceAll(RegExp(r"\s+"), "");
}
