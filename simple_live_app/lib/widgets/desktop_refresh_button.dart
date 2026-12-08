import 'package:flutter/material.dart';
import 'package:simple_live_app/app/app_style.dart';
import 'package:simple_live_app/widgets/rotating_refresh_button.dart';

class DesktopRefreshButton extends StatelessWidget {
  final bool refreshing;
  final Function()? onPressed;
  const DesktopRefreshButton(
      {required this.refreshing, this.onPressed, super.key});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      decoration: BoxDecoration(
        color: Theme.of(context).cardColor,
        borderRadius: AppStyle.radius48,
        boxShadow: [
          BoxShadow(
            color: isDark
                ? Colors.grey.withAlpha(50)
                : AppColors.lightText.withAlpha(18),
            blurRadius: 4,
          ),
        ],
      ),
      width: 40,
      height: 40,
      child: RotatingRefreshButton(
        refreshing: refreshing,
        iconSize: 20,
        padding: EdgeInsets.zero,
        tooltip: '刷新关注列表',
        onPressed: onPressed,
      ),
    );
  }
}
