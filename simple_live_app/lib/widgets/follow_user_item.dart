import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:get/get.dart';
import 'package:remixicon/remixicon.dart';
import 'package:simple_live_app/app/app_style.dart';
import 'package:simple_live_app/app/log.dart';
import 'package:simple_live_app/app/sites.dart';
import 'package:simple_live_app/models/db/follow_user.dart';
import 'package:simple_live_app/services/follow_service.dart';
import 'package:simple_live_app/widgets/async_cached_network_image_provider.dart';
import 'package:simple_live_app/widgets/net_image.dart';
import 'package:simple_live_app/widgets/room_entry_warmup.dart';
import 'dart:ui' as ui;

class FollowUserItemCompactStyle {
  final double avatarSize;
  final double titleFontSize;
  final double metaFontSize;
  final double siteLogoSize;
  final EdgeInsetsGeometry padding;
  final double borderRadius;
  final bool showStatusText;
  final double avatarSpacing;
  final bool outlined;
  final bool glassSurface;

  const FollowUserItemCompactStyle({
    required this.avatarSize,
    required this.titleFontSize,
    required this.metaFontSize,
    required this.siteLogoSize,
    this.padding = const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
    this.borderRadius = 10,
    this.showStatusText = true,
    this.avatarSpacing = 10.0,
    this.outlined = false,
    this.glassSurface = false,
  });

  FollowUserItemCompactStyle copyWith({
    bool? showStatusText,
    bool? glassSurface,
  }) {
    return FollowUserItemCompactStyle(
      avatarSize: avatarSize,
      titleFontSize: titleFontSize,
      metaFontSize: metaFontSize,
      siteLogoSize: siteLogoSize,
      padding: padding,
      borderRadius: borderRadius,
      showStatusText: showStatusText ?? this.showStatusText,
      avatarSpacing: avatarSpacing,
      outlined: outlined,
      glassSurface: glassSurface ?? this.glassSurface,
    );
  }
}

class FollowUserItem extends StatelessWidget {
  final FollowUser item;
  final Function()? onRemove;
  final Function()? onTap;
  final Function()? onLongPress;
  final bool playing;
  final FollowUserItemCompactStyle? compactStyle;
  final ValueListenable<bool>? deferAvatarFetch;
  const FollowUserItem({
    required this.item,
    this.onRemove,
    this.onTap,
    this.onLongPress,
    this.playing = false,
    this.compactStyle,
    this.deferAvatarFetch,
    Key? key,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    var site = Sites.allSites[item.siteId]!;
    if (compactStyle != null) {
      return _buildCompactCard(context, site, compactStyle!);
    }
    final secondaryText = AppColors.secondaryText(context);
    final tile = ListTile(
      contentPadding: AppStyle.edgeInsetsL16.copyWith(right: 4),
      leading: NetImage(
        item.face,
        width: 48,
        height: 48,
        borderRadius: 24,
        resizeToWidth: true,
        cacheWidth: kFollowAvatarCacheWidth,
        asyncDiskCache: true,
      ),
      title: Text.rich(
        TextSpan(
          text: item.userName,
          children: [
            WidgetSpan(
              alignment: ui.PlaceholderAlignment.middle,
              child: Obx(
                () => Offstage(
                  offstage: item.liveStatus.value == 0,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      AppStyle.hGap12,
                      Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          color: item.liveStatus.value == 2
                              ? Colors.green
                              : (Theme.of(context).brightness == Brightness.dark
                                  ? Colors.grey
                                  : Theme.of(context).colorScheme.outline),
                          borderRadius: AppStyle.radius12,
                        ),
                      ),
                      AppStyle.hGap4,
                      Text(
                        getStatus(item.liveStatus.value),
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.normal,
                          color:
                              item.liveStatus.value == 2 ? null : secondaryText,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
      subtitle: Wrap(
        runSpacing: 1.0,
        children: [
          Image.asset(
            site.logo,
            width: 20,
          ),
          AppStyle.hGap4,
          Text(
            site.name,
            style: TextStyle(
              fontSize: 12,
              color: secondaryText,
            ),
            overflow: TextOverflow.ellipsis,
          ),
          if (playing)
            Padding(
              padding: AppStyle.edgeInsetsL8,
              child: Text(
                "正在观看",
                style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(context).colorScheme.primary,
                  fontWeight: FontWeight.bold,
                ),
              ),
            )
          else
            Obx(() {
              if (Get.isRegistered<FollowService>()) {
                FollowService.instance.lastRefreshRevision.value;
              }
              if (item.liveStatus.value != 2 || item.liveStartTime == null) {
                return const SizedBox.shrink();
              }
              return Padding(
                padding: AppStyle.edgeInsetsL8,
                child: Text(
                  '开播了${formatLiveDuration(item.liveStartTime)}',
                  style: TextStyle(
                    fontSize: 12,
                    color: secondaryText,
                    // 与浮层紧凑卡片保持一致：时间文本字宽固定，避免跳字晃动。
                    fontFeatures: const [ui.FontFeature.tabularFigures()],
                  ),
                ),
              );
            }),
        ],
      ),
      trailing: playing
          ? const SizedBox(
              width: 64,
              child: Center(
                child: Icon(
                  Icons.play_arrow,
                ),
              ),
            )
          : (onRemove == null
              ? null
              : _buildRemoveButton(context)),
      onTap: onTap,
      onLongPress: onLongPress,
    );
    return playing || onTap == null ? tile : RoomEntryWarmup(
      source: site.liveSite, roomId: item.roomId, child: tile);
  }

  Widget _buildCompactCard(
    BuildContext context,
    Site site,
    FollowUserItemCompactStyle style,
  ) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final radius = BorderRadius.circular(style.borderRadius);

    final dotSize = style.avatarSize >= 42 ? 7.5 : 6.5;
    final cardColor = style.glassSurface
        ? (playing
            ? (isDark
                ? colorScheme.primary.withAlpha(76)
                : AppColors.lightSelected.withAlpha(220))
            : (isDark
                ? const Color.fromARGB(120, 26, 33, 46)
                : AppColors.lightSurface.withAlpha(215)))
        : (playing
            ? (isDark
                ? colorScheme.primary.withAlpha(30)
                : AppColors.lightSelected)
            : (isDark
                ? (style.outlined
                    ? colorScheme.surfaceContainerHighest.withAlpha(70)
                    : colorScheme.surfaceContainerHighest.withAlpha(34))
                : (style.outlined
                    ? AppColors.lightHover.withAlpha(110)
                    : Colors.transparent)));
    final cardBorder = style.glassSurface
        ? Border.all(
            color: playing
                ? (isDark
                    ? colorScheme.primary.withAlpha(195)
                    : AppColors.lightAccent)
                : (isDark
                    ? Colors.white.withAlpha(24)
                    : AppColors.lightDivider),
            width: playing ? 1.1 : 0.6,
          )
        : (playing
            ? Border.all(
                color: isDark
                    ? colorScheme.primary.withAlpha(115)
                    : AppColors.lightAccent,
                width: 1.0,
              )
            : (style.outlined
                ? Border.all(
                    color: isDark
                        ? theme.dividerColor.withAlpha(28)
                        : AppColors.lightDivider,
                    width: 0.8,
                  )
                : null));
    final titleColor = style.glassSurface
        ? (isDark ? Colors.white.withAlpha(248) : AppColors.lightText)
        : null;
    final metaColor = style.glassSurface
        ? (isDark ? Colors.white.withAlpha(196) : AppColors.lightSecondaryText)
        : AppColors.secondaryText(context);
    final hoverColor = style.glassSurface
        ? (isDark
            ? Colors.white.withAlpha(28)
            : AppColors.lightHover.withAlpha(225))
        : (isDark ? colorScheme.onSurface.withAlpha(16) : AppColors.lightHover);

    final avatar = NetImage(
      item.face,
      width: style.avatarSize,
      height: style.avatarSize,
      borderRadius: style.avatarSize / 2,
      resizeToWidth: true,
      cacheWidth: kFollowAvatarCacheWidth,
      asyncDiskCache: true,
      deferFetch: deferAvatarFetch,
    );

    final card = Ink(
      decoration: BoxDecoration(
        color: cardColor,
        borderRadius: radius,
        border: cardBorder,
      ),
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        hoverColor: hoverColor,
        borderRadius: radius,
        child: Padding(
          padding: style.padding,
          child: Row(
            children: [
              if (style.glassSurface)
                Container(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: isDark
                          ? Colors.white.withAlpha(36)
                          : AppColors.lightDivider,
                      width: 0.8,
                    ),
                  ),
                  child: avatar,
                )
              else
                avatar,
              SizedBox(width: style.avatarSpacing),
              Expanded(
                child: Obx(() {
                  if (Get.isRegistered<FollowService>()) {
                    FollowService.instance.lastRefreshRevision.value;
                  }
                  final status = item.liveStatus.value;
                  final liveDurationText =
                      status == 2 && item.liveStartTime != null
                          ? formatLiveDuration(item.liveStartTime)
                          : '';
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              item.userName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: style.titleFontSize,
                                fontWeight: style.glassSurface
                                    ? FontWeight.w600
                                    : FontWeight.w500,
                                color: titleColor,
                              ),
                            ),
                          ),
                          if (status != 0) ...[
                            const SizedBox(width: 6),
                            Container(
                              width: dotSize,
                              height: dotSize,
                              decoration: BoxDecoration(
                                color: status == 2
                                    ? Colors.green
                                    : (isDark
                                        ? Colors.grey
                                        : colorScheme.outline),
                                borderRadius: AppStyle.radius12,
                              ),
                            ),
                            if (style.showStatusText) ...[
                              const SizedBox(width: 4),
                              Text(
                                getStatus(status),
                                style: TextStyle(
                                  fontSize: style.metaFontSize,
                                  color: style.glassSurface
                                      ? (status == 2
                                          ? (isDark
                                              ? Colors.white.withAlpha(220)
                                              : colorScheme.onSurface)
                                          : (isDark
                                              ? Colors.white.withAlpha(150)
                                              : metaColor))
                                      : (status == 2 ? null : metaColor),
                                ),
                              ),
                            ],
                          ],
                        ],
                      ),
                      SizedBox(height: style.avatarSize >= 42 ? 4 : 2),
                      Row(
                        children: [
                          Image.asset(
                            site.logo,
                            width: style.siteLogoSize,
                            height: style.siteLogoSize,
                            cacheWidth: 48,
                            gaplessPlayback: true,
                          ),
                          const SizedBox(width: 4),
                          Expanded(
                            child: Text.rich(
                              TextSpan(
                                text: site.name,
                                style: TextStyle(
                                  fontSize: style.metaFontSize,
                                  color: metaColor,
                                ),
                                children: [
                                  if (playing)
                                    TextSpan(
                                      text: ' · 正在观看',
                                      style: TextStyle(
                                        fontSize: style.metaFontSize,
                                        color: colorScheme.primary,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    )
                                  else if (liveDurationText.isNotEmpty)
                                    TextSpan(
                                      text: ' 开播了$liveDurationText',
                                      style: TextStyle(
                                        fontSize: style.metaFontSize,
                                        color: metaColor,
                                        // 等宽数字：分钟数跳动时字宽不变，
                                        // 末尾的时间文本不会一格格往右蹭。
                                        fontFeatures: const [
                                          ui.FontFeature.tabularFigures(),
                                        ],
                                      ),
                                    ),
                                ],
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ],
                  );
                }),
              ),
              if (playing) ...[
                const SizedBox(width: 4),
                Icon(
                  Icons.play_arrow_rounded,
                  size: style.avatarSize >= 42 ? 18 : 16,
                  color: colorScheme.primary,
                ),
              ],
            ],
          ),
        ),
      ),
    );
    return playing || onTap == null
        ? card
        : RoomEntryWarmup(source: site.liveSite, roomId: item.roomId, child: card);
  }

  Widget _buildRemoveButton(BuildContext context) {
    final desktop = const {
      TargetPlatform.windows, TargetPlatform.macOS, TargetPlatform.linux,
    }.contains(Theme.of(context).platform);
    final button = IconButton(
      tooltip: desktop ? '双击鼠标右键取消关注' : '双击取消关注',
      // Absorb primary taps so the surrounding ListTile does not open the room.
      onPressed: () {},
      icon: const Icon(Remix.dislike_line),
    );
    return RawGestureDetector(
      behavior: HitTestBehavior.opaque,
      gestures: {
        DoubleTapGestureRecognizer:
            GestureRecognizerFactoryWithHandlers<DoubleTapGestureRecognizer>(
          () => DoubleTapGestureRecognizer(
            supportedDevices: desktop ? const {PointerDeviceKind.mouse} : null,
            allowedButtonsFilter: (buttons) =>
                buttons == (desktop ? kSecondaryMouseButton : kPrimaryButton),
          ),
          (recognizer) => recognizer.onDoubleTap = onRemove,
        ),
      },
      child: button,
    );
  }

  String getStatus(int status) {
    if (status == 0) {
      return "读取中";
    } else if (status == 1) {
      return "未开播";
    } else {
      return "直播中";
    }
  }

  String formatLiveDuration(String? startTimeStampString) {
    if (startTimeStampString == null ||
        startTimeStampString.isEmpty ||
        startTimeStampString == "0") {
      return "";
    }
    try {
      int startTimeStamp = int.parse(startTimeStampString);
      int currentTimeStamp = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      int durationInSeconds = currentTimeStamp - startTimeStamp;

      int hours = durationInSeconds ~/ 3600;
      int minutes = (durationInSeconds % 3600) ~/ 60;

      String hourText = hours > 0 ? '$hours小时' : '';
      String minuteText = minutes > 0 ? '$minutes分钟' : '';

      if (hours == 0 && minutes == 0) {
        return "不足1分钟";
      }

      return '$hourText$minuteText';
    } catch (e) {
      Log.logPrint('格式化开播时长出错: $e');
      return "--小时--分钟";
    }
  }
}
