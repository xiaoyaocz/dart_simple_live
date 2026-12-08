import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('AndroidManifest configures EnableImpeller=false to avoid Vulkan video corruption',
      () {
    final manifest =
        File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
    expect(manifest, contains('io.flutter.embedding.android.EnableImpeller'));
    expect(
      RegExp(
        r'io\.flutter\.embedding\.android\.EnableImpeller"\s+android:value="false"',
      ).hasMatch(manifest),
      isTrue,
    );
  });

  test('ProGuard rules preserve media_kit JNI reflection helpers', () {
    final proguard = File('android/app/proguard-rules.pro').readAsStringSync();
    expect(proguard, contains('-keep class com.alexmercerind.** { *; }'));
  });

  test('Vendored media_kit_video preserves version 2.0.1 for Windows ANGLE patch',
      () {
    final pubspec =
        File('packages/media_kit_video/pubspec.yaml').readAsStringSync();
    expect(RegExp(r'^version:\s*2\.0\.1$', multiLine: true).hasMatch(pubspec),
        isTrue);
  });

  test('Vendored media_kit_video avoids SurfaceProducer and live-stream seeks on Android',
      () {
    final videoOutput = File(
      'packages/media_kit_video/android/src/main/java/com/alexmercerind/media_kit_video/VideoOutput.java',
    ).readAsStringSync();
    final androidController = File(
      'packages/media_kit_video/lib/src/video_controller/android_video_controller/real.dart',
    ).readAsStringSync();
    expect(videoOutput, contains('SurfaceTextureEntry'));
    expect(videoOutput, isNot(contains('createSurfaceProducer')));
    expect(androidController, contains('player.state.duration > Duration.zero'));
  });

  test('Vendored media_kit detaches wakeup before off-thread terminate_destroy',
      () {
    final realPlayer = File(
      'packages/media_kit/lib/src/player/native/player/real.dart',
    ).readAsStringSync();
    expect(realPlayer, contains('Isolate.run'));
    expect(realPlayer, isNot(contains('static final Lock lock')));
  });

  test('Android background service guards startForeground and cleans up on task removal',
      () {
    final service = File(
      'android/app/src/main/kotlin/com/xycz/simple_live/MediaPlaybackForegroundService.kt',
    ).readAsStringSync();
    final mainActivity = File(
      'android/app/src/main/kotlin/com/xycz/simple_live/MainActivity.kt',
    ).readAsStringSync();
    expect(service, contains('override fun onTaskRemoved'));
    expect(service, contains('catch (_: Exception)'));
    expect(mainActivity, contains('var started = false'));
    expect(mainActivity, contains('result.success(started)'));
  });
}
