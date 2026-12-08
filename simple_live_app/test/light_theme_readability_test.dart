import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_live_app/app/app_style.dart';
import 'package:simple_live_app/models/db/follow_user.dart';
import 'package:simple_live_app/services/window_appearance_controller.dart';
import 'package:simple_live_app/widgets/filter_button.dart';
import 'package:simple_live_app/widgets/follow_user_item.dart';
import 'package:simple_live_app/widgets/mobile_material_background.dart';
import 'package:simple_live_app/widgets/settings/settings_switch.dart';

double contrast(Color foreground, Color background) {
  final fg = foreground.computeLuminance();
  final bg = background.computeLuminance();
  return fg > bg ? (fg + .05) / (bg + .05) : (bg + .05) / (fg + .05);
}

void main() {
  final seedOverride = ColorScheme.fromSeed(seedColor: Colors.purple);

  test('浅色主题统一为雾蓝灰配色，消除 M3 染色漂移且保留深色模式', () {
    for (final theme in [
      AppStyle.lightTheme,
      AppStyle.lightThemeFor(seedOverride),
    ]) {
      final colors = theme.colorScheme;
      expect(theme.scaffoldBackgroundColor, const Color(0xFFE9EBEF));
      expect(theme.navigationBarTheme.backgroundColor, const Color(0xFFE0E4EA));
      expect(
          theme.navigationRailTheme.backgroundColor, const Color(0xFFE0E4EA));
      expect(colors.surface, const Color(0xFFF2F4F7));
      expect(theme.cardColor, const Color(0xFFF2F4F7));
      expect(theme.dialogTheme.backgroundColor, const Color(0xFFF2F4F7));
      expect(theme.bottomSheetTheme.backgroundColor, const Color(0xFFF2F4F7));
      expect(theme.popupMenuTheme.color, const Color(0xFFF2F4F7));
      expect(theme.hoverColor, const Color(0xFFDDE2E9));
      expect(colors.surfaceContainerHighest, const Color(0xFFDDE2E9));
      expect(colors.primaryContainer, const Color(0xFFCCDCEE));
      expect(theme.navigationBarTheme.indicatorColor, const Color(0xFFCCDCEE));
      expect(
          theme.navigationRailTheme.indicatorColor, const Color(0xFFCCDCEE));
      expect(colors.primary, const Color(0xFF52749C));
      expect(colors.onSurface, const Color(0xFF303640));
      expect(colors.onSurfaceVariant, const Color(0xFF626C79));

      expect(colors.surfaceTint, Colors.transparent);
      expect(theme.appBarTheme.surfaceTintColor, Colors.transparent);
      expect(theme.navigationBarTheme.surfaceTintColor, Colors.transparent);
      expect(theme.dialogTheme.surfaceTintColor, Colors.transparent);
      expect(theme.bottomSheetTheme.surfaceTintColor, Colors.transparent);
      expect(theme.popupMenuTheme.surfaceTintColor, Colors.transparent);

      for (final surface in [
        AppColors.lightCanvas,
        AppColors.lightNavigation,
        AppColors.lightSurface,
        AppColors.lightHover,
        AppColors.lightSelected,
      ]) {
        expect(contrast(colors.onSurface, surface), greaterThanOrEqualTo(7.0));
      }
      expect(contrast(colors.onSurfaceVariant, AppColors.lightSurface),
          greaterThanOrEqualTo(4.5));
      for (final surface in [
        AppColors.lightCanvas,
        AppColors.lightNavigation,
        AppColors.lightHover,
      ]) {
        expect(contrast(colors.onSurfaceVariant, surface),
            greaterThanOrEqualTo(4.0));
      }
    }

    expect(AppStyle.darkTheme.brightness, Brightness.dark);
    expect(AppStyle.darkTheme.colorScheme.brightness, Brightness.dark);
  });

  test('Windows 五种浅色材质在黑白底图上均保持雾蓝灰中性底色与可读对比度', () {
    final appearance =
        WindowAppearanceController(isWindows: true, isAndroid: false);
    final theme = AppStyle.lightThemeFor(seedOverride);
    for (final material in WindowMaterial.values) {
      appearance.effective.value = material;
      final tint = appearance.tint(theme);
      final materialTheme = appearance.theme(theme);
      if (material != WindowMaterial.solid) {
        expect(materialTheme.navigationRailTheme.backgroundColor?.toARGB32(),
            isNot(0));
        expect(materialTheme.appBarTheme.surfaceTintColor, Colors.transparent);
      }
      for (final backing in [Colors.black, Colors.white]) {
        final surface = Color.alphaBlend(tint, backing);
        expect(contrast(theme.colorScheme.onSurface, surface),
            greaterThanOrEqualTo(7.0),
            reason: material.name);
        expect(contrast(theme.colorScheme.onSurfaceVariant, surface),
            greaterThanOrEqualTo(backing == Colors.white ? 4.0 : 3.5),
            reason: material.name);
      }
    }
  });

  testWidgets('手机五种材质下筛选控件与设置说明维持雾蓝灰配色和可读对比度', (tester) async {
    final appearance =
        WindowAppearanceController(isWindows: false, isAndroid: true);
    final theme = AppStyle.lightThemeFor(seedOverride);
    for (final material in WindowMaterial.values) {
      appearance.effective.value = material;
      await tester.pumpWidget(MaterialApp(
        theme: appearance.theme(theme),
        home: MobileMaterialBackground(
          controller: appearance,
          child: Scaffold(
            body: Column(children: [
              const FilterButton(text: '直播中', selected: true),
              const FilterButton(text: '未开播'),
              SettingsSwitch(
                value: true,
                title: '开播提醒',
                subtitle: '仅提醒正在直播的主播',
                onChanged: (_) {},
              ),
            ]),
          ),
        ),
      ));
      await tester.pumpAndSettle();

      final selectedContainer = tester.widget<Container>(find
          .descendant(
            of: find.byType(FilterButton).first,
            matching: find.byType(Container),
          )
          .first);
      final selectedDeco = selectedContainer.decoration! as BoxDecoration;
      expect(selectedDeco.color, AppColors.lightSelected);
      expect((selectedDeco.border! as Border).top.color, AppColors.lightAccent);
      expect(tester.widget<Text>(find.text('直播中')).style!.color,
          AppColors.lightText);

      final materialBox = find
          .descendant(
            of: find.byType(MobileMaterialBackground),
            matching: find.byType(DecoratedBox),
          )
          .first;
      final decoration =
          tester.widget<DecoratedBox>(materialBox).decoration as BoxDecoration;
      final surfaces = decoration.gradient?.colors ?? [decoration.color!];
      for (final label in ['未开播', '仅提醒正在直播的主播']) {
        final color = tester.widget<Text>(find.text(label)).style!.color!;
        expect(color, AppColors.lightSecondaryText);
        for (final surface in surfaces) {
          expect(contrast(color, surface), greaterThanOrEqualTo(4.0),
              reason: material.name);
        }
      }
    }
  });

  testWidgets('关注列表的平台名和开播时长采用雾蓝灰辅助文字并保持清晰可读', (tester) async {
    final start = DateTime.now().subtract(const Duration(minutes: 30));
    final streamer = FollowUser(
      id: 'douyin_test',
      roomId: 'test',
      siteId: 'douyin',
      userName: '测试主播',
      face: '',
      addTime: start,
    )
      ..liveStatus.value = 2
      ..liveStartTime = (start.millisecondsSinceEpoch ~/ 1000).toString();
    final theme = AppStyle.lightThemeFor(seedOverride);
    await tester.pumpWidget(MaterialApp(
      theme: theme,
      home: Scaffold(body: FollowUserItem(item: streamer)),
    ));
    for (final label in [find.text('抖音直播'), find.textContaining('开播了')]) {
      final color = tester.widget<Text>(label).style!.color!;
      expect(color, AppColors.lightSecondaryText);
      expect(contrast(color, theme.scaffoldBackgroundColor),
          greaterThanOrEqualTo(4.0));
    }
  });
}
