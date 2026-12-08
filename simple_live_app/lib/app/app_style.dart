import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';

class AppColors {
  /// 现代极简雾蓝灰浅色系语义色板（单一真相源）
  static const lightCanvas = Color(0xFFE9EBEF);
  static const lightNavigation = Color(0xFFE0E4EA);
  static const lightSurface = Color(0xFFF2F4F7);
  static const lightHover = Color(0xFFDDE2E9);
  static const lightSelected = Color(0xFFCCDCEE);
  static const lightAccent = Color(0xFF52749C);
  static const lightText = Color(0xFF303640);
  static const lightSecondaryText = Color(0xFF626C79);
  static const lightDivider = Color(0xFFD1D7E0);
  static const lightOutline = Color(0xFF8C96A5);
  static const lightError = Color(0xFFB84A4A);
  static const lightErrorContainer = Color(0xFFF1E0E0);
  static const lightOnErrorContainer = Color(0xFF6B2828);

  /// 中性雾蓝灰 ColorScheme：固定中性表面与交互层级，消除 Material 3 染色漂移。
  static ColorScheme mistLight([ColorScheme? _]) => const ColorScheme(
        brightness: Brightness.light,
        primary: lightAccent,
        onPrimary: Colors.white,
        primaryContainer: lightSelected,
        onPrimaryContainer: lightText,
        secondary: lightAccent,
        onSecondary: Colors.white,
        secondaryContainer: lightSelected,
        onSecondaryContainer: lightText,
        tertiary: lightSecondaryText,
        onTertiary: Colors.white,
        tertiaryContainer: lightHover,
        onTertiaryContainer: lightText,
        error: lightError,
        onError: Colors.white,
        errorContainer: lightErrorContainer,
        onErrorContainer: lightOnErrorContainer,
        surface: lightSurface,
        surfaceBright: lightSurface,
        surfaceDim: lightHover,
        surfaceContainerLowest: lightSurface,
        surfaceContainerLow: lightSurface,
        surfaceContainer: lightNavigation,
        surfaceContainerHigh: lightSurface,
        surfaceContainerHighest: lightHover,
        onSurface: lightText,
        onSurfaceVariant: lightSecondaryText,
        outline: lightOutline,
        outlineVariant: lightDivider,
        surfaceTint: Colors.transparent,
        shadow: Color(0x1F303640),
        scrim: Color(0x521F242D),
        inverseSurface: lightText,
        onInverseSurface: lightSurface,
        inversePrimary: lightSelected,
      );

  static Color secondaryText(BuildContext context) {
    final theme = Theme.of(context);
    return theme.brightness == Brightness.dark
        ? Colors.grey
        : theme.colorScheme.onSurfaceVariant;
  }

  static ColorScheme lightColorScheme = mistLight();
  static ColorScheme darkColorScheme = ColorScheme.fromSeed(
    seedColor: lightAccent,
    brightness: Brightness.dark,
  );

  static const Color black333 = Color(0xFF333333);
}

class AppStyle {
  static final ThemeData lightTheme = lightThemeFor(AppColors.lightColorScheme);

  static ThemeData lightThemeFor(ColorScheme accent) {
    final colors = AppColors.mistLight(accent);
    final overlayStates = WidgetStateProperty.resolveWith<Color?>((states) {
      if (states.contains(WidgetState.pressed)) {
        return AppColors.lightSelected.withAlpha(140);
      }
      if (states.contains(WidgetState.hovered) ||
          states.contains(WidgetState.focused)) {
        return AppColors.lightHover;
      }
      return null;
    });

    return ThemeData(
      colorScheme: colors,
      scaffoldBackgroundColor: AppColors.lightCanvas,
      canvasColor: AppColors.lightSurface,
      cardColor: AppColors.lightSurface,
      hoverColor: AppColors.lightHover,
      focusColor: AppColors.lightHover,
      highlightColor: AppColors.lightSelected.withAlpha(110),
      splashColor: AppColors.lightSelected.withAlpha(140),
      dividerColor: AppColors.lightDivider,
      dividerTheme: const DividerThemeData(
        color: AppColors.lightDivider,
        thickness: 1,
        space: 1,
      ),
      iconTheme: const IconThemeData(color: AppColors.lightText),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: AppColors.lightNavigation,
        surfaceTintColor: Colors.transparent,
        indicatorColor: AppColors.lightSelected,
        iconTheme: WidgetStateProperty.resolveWith<IconThemeData?>(
          (states) => IconThemeData(
            color: states.contains(WidgetState.selected)
                ? AppColors.lightAccent
                : AppColors.lightSecondaryText,
          ),
        ),
        labelTextStyle: WidgetStateProperty.resolveWith<TextStyle?>(
          (states) => TextStyle(
            fontSize: 12,
            fontWeight: states.contains(WidgetState.selected)
                ? FontWeight.w600
                : FontWeight.normal,
            color: states.contains(WidgetState.selected)
                ? AppColors.lightAccent
                : AppColors.lightSecondaryText,
          ),
        ),
      ),
      navigationRailTheme: const NavigationRailThemeData(
        backgroundColor: AppColors.lightNavigation,
        indicatorColor: AppColors.lightSelected,
        selectedIconTheme: IconThemeData(color: AppColors.lightAccent),
        unselectedIconTheme: IconThemeData(color: AppColors.lightSecondaryText),
        selectedLabelTextStyle: TextStyle(
          color: AppColors.lightAccent,
          fontWeight: FontWeight.w600,
        ),
        unselectedLabelTextStyle: TextStyle(
          color: AppColors.lightSecondaryText,
        ),
      ),
      dialogTheme: const DialogThemeData(
        backgroundColor: AppColors.lightSurface,
        surfaceTintColor: Colors.transparent,
        titleTextStyle: TextStyle(
          fontSize: 18,
          fontWeight: FontWeight.w600,
          color: AppColors.lightText,
        ),
        contentTextStyle: TextStyle(
          fontSize: 14,
          color: AppColors.lightText,
        ),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: AppColors.lightSurface,
        modalBackgroundColor: AppColors.lightSurface,
        surfaceTintColor: Colors.transparent,
      ),
      popupMenuTheme: const PopupMenuThemeData(
        color: AppColors.lightSurface,
        surfaceTintColor: Colors.transparent,
        textStyle: TextStyle(color: AppColors.lightText),
      ),
      dropdownMenuTheme: const DropdownMenuThemeData(
        menuStyle: MenuStyle(
          backgroundColor: WidgetStatePropertyAll(AppColors.lightSurface),
          surfaceTintColor: WidgetStatePropertyAll(Colors.transparent),
        ),
      ),
      menuTheme: const MenuThemeData(
        style: MenuStyle(
          backgroundColor: WidgetStatePropertyAll(AppColors.lightSurface),
          surfaceTintColor: WidgetStatePropertyAll(Colors.transparent),
        ),
      ),
      cardTheme: const CardThemeData(
        color: AppColors.lightSurface,
        surfaceTintColor: Colors.transparent,
      ),
      drawerTheme: const DrawerThemeData(
        backgroundColor: AppColors.lightSurface,
        surfaceTintColor: Colors.transparent,
      ),
      listTileTheme: const ListTileThemeData(
        textColor: AppColors.lightText,
        iconColor: AppColors.lightSecondaryText,
        selectedColor: AppColors.lightAccent,
        selectedTileColor: AppColors.lightSelected,
      ),
      tabBarTheme: TabBarThemeData(
        labelColor: AppColors.lightAccent,
        unselectedLabelColor: AppColors.lightSecondaryText,
        indicatorColor: AppColors.lightAccent,
        dividerColor: AppColors.lightDivider,
        overlayColor: overlayStates,
      ),
      chipTheme: const ChipThemeData(
        backgroundColor: AppColors.lightSurface,
        selectedColor: AppColors.lightSelected,
        side: BorderSide(color: AppColors.lightDivider),
        labelStyle: TextStyle(color: AppColors.lightText),
        secondaryLabelStyle: TextStyle(color: AppColors.lightAccent),
        checkmarkColor: AppColors.lightAccent,
      ),
      inputDecorationTheme: const InputDecorationTheme(
        fillColor: AppColors.lightSurface,
        hoverColor: AppColors.lightHover,
        hintStyle: TextStyle(color: AppColors.lightSecondaryText),
        labelStyle: TextStyle(color: AppColors.lightSecondaryText),
        floatingLabelStyle: TextStyle(color: AppColors.lightAccent),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(foregroundColor: AppColors.lightAccent)
            .copyWith(overlayColor: overlayStates),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: ButtonStyle(overlayColor: overlayStates),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith<Color>(
          (states) => states.contains(WidgetState.selected)
              ? Colors.white
              : AppColors.lightSecondaryText,
        ),
        trackColor: WidgetStateProperty.resolveWith<Color>(
          (states) => states.contains(WidgetState.selected)
              ? AppColors.lightAccent
              : AppColors.lightHover,
        ),
        trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: AppColors.lightText,
          borderRadius: BorderRadius.circular(6),
        ),
        textStyle: const TextStyle(
          color: AppColors.lightSurface,
          fontSize: 12,
        ),
      ),
      snackBarTheme: const SnackBarThemeData(
        backgroundColor: AppColors.lightText,
        contentTextStyle: TextStyle(color: AppColors.lightSurface),
      ),
      useMaterial3: true,
      fontFamily: Platform.isWindows ? "Microsoft YaHei" : null,
      visualDensity: VisualDensity.standard,
      appBarTheme: AppBarTheme(
        centerTitle: true,
        backgroundColor: AppColors.lightCanvas,
        surfaceTintColor: Colors.transparent,
        scrolledUnderElevation: 0,
        titleTextStyle: const TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.w600,
          color: AppColors.lightText,
        ),
        foregroundColor: AppColors.lightText,
        iconTheme: const IconThemeData(color: AppColors.lightText),
        systemOverlayStyle: SystemUiOverlayStyle.dark.copyWith(
          systemNavigationBarColor: Colors.transparent,
        ),
      ),
    );
  }

  static ThemeData darkTheme = ThemeData.dark().copyWith(
    colorScheme: AppColors.darkColorScheme,
    dividerTheme: DividerThemeData(
      color: Colors.grey.withAlpha(25),
      thickness: 1,
      space: 1,
    ),
    visualDensity: VisualDensity.standard,
    textTheme: ThemeData.dark().textTheme.apply(
          fontFamily: Platform.isWindows ? "Microsoft YaHei" : null,
        ),
    primaryTextTheme: ThemeData().textTheme.apply(
          fontFamily: Platform.isWindows ? "Microsoft YaHei" : null,
        ),
    appBarTheme: AppBarTheme(
      //elevation: 0,

      centerTitle: true,
      titleTextStyle: const TextStyle(
        fontSize: 16,
        color: Colors.white,
      ),
      foregroundColor: Colors.white,
      systemOverlayStyle: SystemUiOverlayStyle.light.copyWith(
        systemNavigationBarColor: Colors.transparent,
      ),
    ),
    // radioTheme: RadioThemeData(
    //   fillColor: MaterialStateProperty.all(AppColors.darkColorScheme.primary),
    // ),
    // checkboxTheme: CheckboxThemeData(
    //   fillColor: MaterialStateProperty.all(AppColors.darkColorScheme.primary),
    // ),
    // tabBarTheme: TabBarTheme(
    //   labelColor: AppColors.darkColorScheme.primary,
    //   unselectedLabelColor: Colors.white70,
    //   indicator: RectangularIndicator(
    //     color: Colors.white.withAlpha(50),
    //     topLeftRadius: 24,
    //     bottomLeftRadius: 24,
    //     topRightRadius: 24,
    //     bottomRightRadius: 24,
    //     verticalPadding: 8,
    //     horizontalPadding: 0,
    //   ),
    // ),
  );
  static const vGap4 = SizedBox(
    height: 4,
  );
  static const vGap8 = SizedBox(
    height: 8,
  );
  static const vGap12 = SizedBox(
    height: 12,
  );
  static const vGap24 = SizedBox(
    height: 24,
  );
  static const vGap32 = SizedBox(
    height: 32,
  );
  static const vGap48 = SizedBox(
    height: 48,
  );

  static const hGap4 = SizedBox(
    width: 4,
  );
  static const hGap8 = SizedBox(
    width: 8,
  );
  static const hGap12 = SizedBox(
    width: 12,
  );
  static const hGap16 = SizedBox(
    width: 16,
  );

  static const hGap24 = SizedBox(
    width: 24,
  );
  static const hGap32 = SizedBox(
    width: 32,
  );
  static const hGap48 = SizedBox(
    width: 48,
  );

  static const edgeInsetsH4 = EdgeInsets.symmetric(horizontal: 4);
  static const edgeInsetsH8 = EdgeInsets.symmetric(horizontal: 8);
  static const edgeInsetsH12 = EdgeInsets.symmetric(horizontal: 12);
  static const edgeInsetsH16 = EdgeInsets.symmetric(horizontal: 16);
  static const edgeInsetsH20 = EdgeInsets.symmetric(horizontal: 20);
  static const edgeInsetsH24 = EdgeInsets.symmetric(horizontal: 24);

  static const edgeInsetsV4 = EdgeInsets.symmetric(vertical: 4);
  static const edgeInsetsV8 = EdgeInsets.symmetric(vertical: 8);
  static const edgeInsetsV12 = EdgeInsets.symmetric(vertical: 12);
  static const edgeInsetsV24 = EdgeInsets.symmetric(vertical: 24);

  static const edgeInsetsA4 = EdgeInsets.all(4);
  static const edgeInsetsA8 = EdgeInsets.all(8);
  static const edgeInsetsA12 = EdgeInsets.all(12);
  static const edgeInsetsA16 = EdgeInsets.all(16);
  static const edgeInsetsA20 = EdgeInsets.all(20);
  static const edgeInsetsA24 = EdgeInsets.all(24);

  static const edgeInsetsR4 = EdgeInsets.only(right: 4);
  static const edgeInsetsR8 = EdgeInsets.only(right: 8);
  static const edgeInsetsR12 = EdgeInsets.only(right: 12);
  static const edgeInsetsR16 = EdgeInsets.only(right: 16);
  static const edgeInsetsR20 = EdgeInsets.only(right: 20);
  static const edgeInsetsR24 = EdgeInsets.only(right: 24);

  static const edgeInsetsL4 = EdgeInsets.only(left: 4);
  static const edgeInsetsL8 = EdgeInsets.only(left: 8);
  static const edgeInsetsL12 = EdgeInsets.only(left: 12);
  static const edgeInsetsL16 = EdgeInsets.only(left: 16);
  static const edgeInsetsL20 = EdgeInsets.only(left: 20);
  static const edgeInsetsL24 = EdgeInsets.only(left: 24);

  static const edgeInsetsT4 = EdgeInsets.only(top: 4);
  static const edgeInsetsT8 = EdgeInsets.only(top: 8);
  static const edgeInsetsT12 = EdgeInsets.only(top: 12);
  static const edgeInsetsT24 = EdgeInsets.only(top: 24);

  static const edgeInsetsB4 = EdgeInsets.only(bottom: 4);
  static const edgeInsetsB8 = EdgeInsets.only(bottom: 8);
  static const edgeInsetsB12 = EdgeInsets.only(bottom: 12);
  static const edgeInsetsB24 = EdgeInsets.only(bottom: 24);

  static BorderRadius radius4 = BorderRadius.circular(4);
  static BorderRadius radius8 = BorderRadius.circular(8);
  static BorderRadius radius12 = BorderRadius.circular(12);
  static BorderRadius radius24 = BorderRadius.circular(24);
  static BorderRadius radius32 = BorderRadius.circular(32);
  static BorderRadius radius48 = BorderRadius.circular(48);

  /// 顶部状态栏的高度
  static double get statusBarHeight => MediaQuery.paddingOf(Get.context!).top;

  /// 底部导航条的高度
  static double get bottomBarHeight =>
      MediaQuery.paddingOf(Get.context!).bottom;

  static const Divider divider = Divider(
    height: 1,
    thickness: 1,
    indent: 16,
    endIndent: 16,
  );
}
