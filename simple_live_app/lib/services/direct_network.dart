import 'dart:io';

import 'package:flutter_inappwebview/flutter_inappwebview.dart';

/// Applied before any HTTP clients are created. Native media and WebViews
/// have their own network stacks.
class DirectNetwork extends HttpOverrides {
  static void initialize() {
    if (Platform.isWindows || Platform.isAndroid) {
      HttpOverrides.global = DirectNetwork();
    }
  }

  static Future<void>? _webViewOverride;

  static Future<void> ensureWebViewDirect() async {
    if (!Platform.isAndroid) return;
    final pending = _webViewOverride ??= _configureWebView();
    try {
      await pending;
    } catch (_) {
      if (identical(_webViewOverride, pending)) _webViewOverride = null;
      rethrow;
    }
  }

  static Future<void> _configureWebView() async {
    if (!await WebViewFeature.isFeatureSupported(
        WebViewFeature.PROXY_OVERRIDE)) {
      throw UnsupportedError('Android WebView does not support direct routing');
    }
    await ProxyController.instance()
        .setProxyOverride(
          settings: ProxySettings(directs: ['*']),
        )
        .timeout(const Duration(seconds: 3));
  }

  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context)..findProxy = (_) => 'DIRECT';
}
