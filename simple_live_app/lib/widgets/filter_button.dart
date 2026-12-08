import 'package:flutter/material.dart';
import 'package:simple_live_app/app/app_style.dart';

class FilterButton extends StatelessWidget {
  final bool selected;
  final String text;
  final Function()? onTap;
  const FilterButton({
    this.selected = false,
    required this.text,
    this.onTap,
    Key? key,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    return InkWell(
      borderRadius: AppStyle.radius24,
      hoverColor: dark ? null : AppColors.lightHover,
      onTap: onTap,
      child: Container(
        padding: AppStyle.edgeInsetsH12.copyWith(top: 4, bottom: 4),
        decoration: BoxDecoration(
          color: selected && !dark ? AppColors.lightSelected : null,
          border: Border.all(
              color: selected
                  ? (dark
                      ? theme.textTheme.bodyMedium!.color!
                      : AppColors.lightAccent)
                  : dark
                      ? Colors.grey
                      : colors.outline),
          borderRadius: AppStyle.radius24,
        ),
        child: Text(
          text,
          style: theme.textTheme.bodyMedium!.copyWith(
            color: selected
                ? (dark ? null : AppColors.lightText)
                : AppColors.secondaryText(context),
            fontWeight: selected && !dark ? FontWeight.w600 : null,
          ),
        ),
      ),
    );
  }
}
