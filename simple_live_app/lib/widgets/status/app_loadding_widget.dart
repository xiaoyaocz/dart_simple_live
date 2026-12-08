import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:simple_live_app/app/app_style.dart';

class AppLoaddingWidget extends StatelessWidget {
  const AppLoaddingWidget({Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Center(
      child: Container(
        padding: AppStyle.edgeInsetsA12,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: Theme.of(context).cardColor,
          boxShadow: isDark
              ? []
              : [
                  BoxShadow(
                    blurRadius: 4,
                    color: AppColors.lightText.withAlpha(18),
                  )
                ],
        ),
        child: const CupertinoActivityIndicator(
          radius: 10,
        ),
      ),
    );
  }
}
