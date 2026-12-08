/// Returns whether [error] indicates a missing or unloadable native library /
/// Native Asset binding (for example QuickJS `JS_NewRuntime`).
bool isNativeAssetLoadError(Object error) {
  final text = error.toString().toLowerCase();
  return text.contains("couldn't resolve native function") ||
      text.contains('no asset with id') ||
      text.contains('no available native assets') ||
      text.contains('js_newruntime') ||
      text.contains('failed to load dynamic library') ||
      text.contains('dart_quickjs');
}
