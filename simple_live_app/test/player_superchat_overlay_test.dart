import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_live_app/app/sites.dart';
import 'package:simple_live_app/modules/live_room/live_room_controller.dart';
import 'package:simple_live_app/modules/live_room/player/player_controls.dart';
import 'package:simple_live_core/simple_live_core.dart';

void main() {
  testWidgets('新 SC 不会重新显示已从播放器消失的历史 SC', (tester) async {
    final controller =
        LiveRoomController(pSite: Sites.allSites['bilibili']!, pRoomId: 'test');
    LiveSuperChatMessage message(String text) {
      final now = DateTime.now();
      return LiveSuperChatMessage(
        backgroundBottomColor: '#000000',
        backgroundColor: '#FFFFFF',
        endTime: now.add(const Duration(minutes: 2)),
        face: '',
        message: text,
        price: 30,
        startTime: now,
        userName: 'test',
      );
    }

    controller.superChats.add(message('previous'));
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: PlayerSuperChatOverlay(controller: controller)),
    ));
    expect(find.text('previous'), findsOneWidget);
    await tester.pump(const Duration(seconds: 15));
    expect(find.text('previous'), findsNothing);

    controller.superChats.add(message('new'));
    await tester.pump();
    expect(find.text('new'), findsOneWidget);
    expect(find.text('previous'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
