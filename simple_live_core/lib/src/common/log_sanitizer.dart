const String kRedactedPlaceholder = '<redacted>';

const Set<String> _sensitiveHeaderKeys = <String>{
  'cookie',
  'set-cookie',
  'authorization',
  'proxy-authorization',
  'x-csrf-token',
  'x-bili-ticket',
};

const Set<String> _sensitiveQueryKeys = <String>{
  'cookie',
  'token',
  'mstoken',
  'a_bogus',
  'sign',
  'wssecret',
  'sessdata',
  'bili_jct',
  'csrf',
  'key',
  'secret',
  'auth',
  'signature',
  'access_key',
};

final RegExp _inlineAuthHeaderPattern = RegExp(
  r'\b(authorization|proxy-authorization)\s*:\s*(?:(?:Bearer|Basic)\s+)?[^\s;\r\n]+',
  caseSensitive: false,
);

final RegExp _inlineCookieHeaderPattern = RegExp(
  r'\b(cookie|set-cookie|x-csrf-token|x-bili-ticket)\s*:\s*[^;\s\r\n]+(?:\s*;\s*(?:(?:Max-Age|Expires|Path|Domain|SameSite|HttpOnly|Secure)\b[^;\r\n]*|[^;\s\r\n]+))*',
  caseSensitive: false,
);

final RegExp _inlineKeyValuePattern = RegExp(
  r'([?&;,\s]|^)(SESSDATA|bili_jct|ttwid|DedeUserID|msToken|a_bogus|wsSecret|token|access_key|csrf|signature)\s*=\s*([^&\s;\r\n]+)',
  caseSensitive: false,
);

/// 对请求头或响应头中的敏感字段进行脱敏处理。
Map<String, dynamic> redactHeaders(Map<dynamic, dynamic> headers) {
  final sanitized = <String, dynamic>{};
  for (final entry in headers.entries) {
    final key = entry.key?.toString() ?? '';
    if (key.isEmpty) continue;
    if (_sensitiveHeaderKeys.contains(key.toLowerCase())) {
      sanitized[key] = entry.value is List
          ? List<String>.filled((entry.value as List).length, kRedactedPlaceholder)
          : kRedactedPlaceholder;
    } else {
      sanitized[key] = entry.value;
    }
  }
  return sanitized;
}

/// 对查询参数中的签名、Token 等敏感键值进行脱敏处理。
Map<String, dynamic> redactQueryParameters(Map<String, dynamic> params) {
  if (params.isEmpty) return const <String, dynamic>{};
  final sanitized = <String, dynamic>{};
  for (final entry in params.entries) {
    final lower = entry.key.toLowerCase();
    sanitized[entry.key] = _sensitiveQueryKeys.contains(lower)
        ? kRedactedPlaceholder
        : entry.value;
  }
  return sanitized;
}

/// 对 URL 中的敏感查询参数进行脱敏，保留路径与非敏感诊断参数。
String redactUri(Uri uri) {
  if (!uri.hasQuery || uri.queryParametersAll.isEmpty) {
    return uri.toString();
  }
  var changed = false;
  final nextParams = <String, List<String>>{};
  for (final entry in uri.queryParametersAll.entries) {
    if (_sensitiveQueryKeys.contains(entry.key.toLowerCase())) {
      changed = true;
      nextParams[entry.key] = List<String>.filled(
        entry.value.isEmpty ? 1 : entry.value.length,
        kRedactedPlaceholder,
      );
    } else {
      nextParams[entry.key] = entry.value;
    }
  }
  if (!changed) return uri.toString();
  final pairs = <String>[];
  for (final entry in nextParams.entries) {
    final encodedKey = Uri.encodeQueryComponent(entry.key);
    for (final value in entry.value) {
      if (value == kRedactedPlaceholder) {
        pairs.add('$encodedKey=$kRedactedPlaceholder');
      } else {
        pairs.add('$encodedKey=${Uri.encodeQueryComponent(value)}');
      }
    }
  }
  return uri.replace(query: pairs.join('&')).toString();
}

/// 对日志正文或异常文本中的 Cookie、Token、签名等敏感字段脱敏，保留中文与错误诊断信息。
String sanitizeLogText(String text) {
  if (text.isEmpty) return text;
  var sanitized = text.replaceAllMapped(
    _inlineAuthHeaderPattern,
    (match) => '${match.group(1)}: $kRedactedPlaceholder',
  );
  sanitized = sanitized.replaceAllMapped(
    _inlineCookieHeaderPattern,
    (match) => '${match.group(1)}: $kRedactedPlaceholder',
  );
  sanitized = sanitized.replaceAllMapped(
    _inlineKeyValuePattern,
    (match) => '${match.group(1)}${match.group(2)}=$kRedactedPlaceholder',
  );
  return sanitized;
}
