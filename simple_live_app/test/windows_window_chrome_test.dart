import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_live_app/widgets/app_top_bar.dart';
import 'package:simple_live_app/widgets/windows_window_chrome.dart';

void main() {
  const channel = MethodChannel('simple_live/window_chrome');
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <MethodCall>[];

  setUp(() {
    calls.clear();
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
  });

  Future<void> sendState(Map<String, bool> state) async {
    await messenger.handlePlatformMessage(
      channel.name,
      const StandardMethodCodec().encodeMethodCall(MethodCall('state', state)),
      (_) {},
    );
  }

  testWidgets('caption buttons stay fixed across routes and window modes',
      (tester) async {
    Widget page(BuildContext context, String title, {List<Widget>? actions}) =>
        Scaffold(
            appBar: appTopBar(context, title: Text(title), actions: actions));
    await tester.pumpWidget(MaterialApp(
      builder: (_, child) => WindowsWindowChrome(child: child!),
      home: Builder(
          builder: (context) => page(context, '首页', actions: [
                IconButton(
                  tooltip: '下一页',
                  onPressed: () =>
                      Navigator.of(context).push<void>(MaterialPageRoute(
                    builder: (context) => page(context, '设置'),
                  )),
                  icon: const Icon(Icons.settings),
                ),
              ])),
    ));
    await tester.pumpAndSettle();
    final close = find.byTooltip('关闭');
    final initial = tester.getRect(close);
    expect(initial.right, 800);
    expect(tester.getRect(find.byTooltip('下一页')).right,
        lessThan(tester.getRect(find.byTooltip('最小化')).left));

    await tester.tap(find.byTooltip('下一页'));
    await tester.pumpAndSettle();
    expect(find.text('设置'), findsOneWidget);
    expect(tester.getRect(close), initial);

    const blank = Offset(430, 24);
    await tester.tapAt(blank);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tapAt(blank);
    await tester.pumpAndSettle();
    expect(calls.last.method, 'toggleMaximize');

    await sendState({'maximized': true});
    await tester.pump();
    expect(find.byTooltip('还原'), findsOneWidget);
    expect(tester.getRect(close), initial);
    await tester.tap(find.byTooltip('还原'));
    expect(calls.last.method, 'toggleMaximize');

    await sendState({'hidden': true});
    await tester.pump();
    expect(close, findsNothing);
    await sendState({'maximized': false});
    await tester.pump();
    expect(tester.getRect(close), initial);
  });

  testWidgets('narrow toolbar keeps page actions reachable and isolated',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 520));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    var refreshes = 0;
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData.dark(),
      builder: (_, child) => WindowsWindowChrome(child: child!),
      home: Builder(
          builder: (context) => Scaffold(
                  appBar: appTopBar(
                context,
                title: const Text('直播间'),
                actions: [
                  for (var i = 0; i < 5; i++)
                    IconButton(
                        onPressed: () {}, icon: const Icon(Icons.grid_view)),
                  IconButton(
                    tooltip: '刷新',
                    onPressed: () => refreshes++,
                    icon: const Icon(Icons.refresh),
                  ),
                ],
              ))),
    ));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byTooltip('刷新'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('刷新'));
    expect(refreshes, 1);
    expect(calls.where((call) => call.method == 'toggleMaximize'), isEmpty);
    expect(tester.getRect(find.byTooltip('关闭')).right, 360);
    expect(tester.takeException(), isNull);
  });
}
