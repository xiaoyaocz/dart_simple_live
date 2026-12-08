import 'package:dart_quickjs/dart_quickjs.dart';
import 'package:simple_live_core/simple_live_core.dart';
import 'package:test/test.dart';

void main() {
  setUp(() {
    CoreLog.enableLog = false;
  });

  tearDown(() async {
    await DouyinSignWorker.instance.dispose();
    await DouyuSignWorker.instance.dispose();
  });

  test('QuickJS 原生运行库可用，能创建 JsRuntime 并完成脚本求值', () {
    final runtime = JsRuntime(
      memoryLimit: 4 * 1024 * 1024,
      maxStackSize: 128 * 1024,
    );
    try {
      final value = runtime.eval('(function(a,b){return a+b;})(19,23)');
      expect(value, 42);
    } finally {
      runtime.dispose();
    }
  });

  test('DouyinSign 与 DouyuSign 同步及后台 Isolate 签名均正常返回', () async {
    const unsignedUrl =
        'https://live.douyin.com/webcast/room/web/enter/?aid=6383&web_rid=610094830592&msToken=tok123';
    final syncUrl = DouyinSign.getAbogusUrl(
      unsignedUrl,
      DouyinSign.defaultUserAgent,
    );
    expect(Uri.parse(syncUrl).queryParameters['a_bogus'], isNotEmpty);

    await DouyinSign.warmUp();
    final asyncUrl = await DouyinSign.getAbogusUrlAsync(
      unsignedUrl,
      DouyinSign.defaultUserAgent,
    );
    expect(Uri.parse(asyncUrl).queryParameters['a_bogus'], isNotEmpty);

    final wsSig = await DouyinSign.getSignatureAsync(
      '7376429659866598196',
      '123456789012',
    );
    expect(wsSig, isNotEmpty);

    const sampleScript =
        'function ub98484234(e,t,n){return "v=1&did="+t+"&tt="+n+"&sign="+CryptoJS.MD5(e+t+n).toString();}';
    final syncDouyu = DouyuSign.getSign(sampleScript, '7777');
    expect(syncDouyu, contains('sign='));

    await DouyuSign.warmUp();
    final asyncDouyu = await DouyuSign.getSignAsync(sampleScript, '8888');
    expect(asyncDouyu, contains('sign='));
  });

  test('isNativeAssetLoadError 准确识别 JS_NewRuntime 缺失异常并快速透传', () {
    final err = ArgumentError(
      "Couldn't resolve native function 'JS_NewRuntime' in "
      "'package:dart_quickjs/src/quickjs_bindings.g.dart' : "
      "No asset with id 'package:dart_quickjs/src/quickjs_bindings.g.dart' found. "
      'No available native assets.',
    );
    expect(isNativeAssetLoadError(err), isTrue);
    expect(isNativeAssetLoadError(StateError('normal error')), isFalse);
  });
}
