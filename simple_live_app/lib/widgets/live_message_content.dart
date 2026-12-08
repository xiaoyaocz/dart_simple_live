import 'package:extended_image/extended_image.dart';
import 'package:flutter/material.dart';
import 'package:simple_live_app/app/app_style.dart';
import 'package:simple_live_core/simple_live_core.dart';
import 'danmaku/models/danmaku_content_item.dart';

/// Equal providers share Flutter's decoded image/animation stream and the
/// existing app disk cache. Decode to at most 96px high, not full-size stickers.
ImageProvider emoticonImageProvider(LiveEmoticon image) =>
    ResizeImage.resizeIfNeeded(
        null,
        96,
        ExtendedNetworkImageProvider(image.url,
            cache: true,
            cacheMaxAge: const Duration(days: 7),
            timeLimit: const Duration(seconds: 4),
            retries: 0,
            printError: false,
            headers: image.headers));

List<DanmakuSpan> emoticonDanmakuSpans(List<LiveMessagePart> parts) => [
      for (final part in parts)
        if (part.emoticon case final LiveEmoticon image)
          DanmakuSpan.image(part.text, emoticonImageProvider(image),
              aspectRatio: image.aspectRatio)
        else
          DanmakuSpan.text(part.text),
    ];

/// High-contrast, platform-consistent colors for chat panels in light and dark modes.
class ChatPanelPalette {
  const ChatPanelPalette({
    required this.surface,
    required this.tabBarSurface,
    required this.composerBarSurface,
    required this.composerFieldSurface,
    required this.divider,
    required this.bubbleFill,
    required this.bubbleBorder,
    required this.nickname,
    required this.body,
    required this.systemNotice,
    required this.actionLink,
    required this.selfBubbleFill,
    required this.selfAccent,
    required this.tabSelected,
    required this.tabUnselected,
  });

  final Color surface;
  final Color tabBarSurface;
  final Color composerBarSurface;
  final Color composerFieldSurface;
  final Color divider;
  final Color bubbleFill;
  final Color bubbleBorder;
  final Color nickname;
  final Color body;
  final Color systemNotice;
  final Color actionLink;
  final Color selfBubbleFill;
  final Color selfAccent;
  final Color tabSelected;
  final Color tabUnselected;

  static const ChatPanelPalette dark = ChatPanelPalette(
    surface: Color(0xFF141820),
    tabBarSurface: Color(0xFF181D27),
    composerBarSurface: Color(0xFF181D27),
    composerFieldSurface: Color(0xFF232B3A),
    divider: Color(0xFF283244),
    bubbleFill: Color(0xFF1E2532),
    bubbleBorder: Color(0xFF313C4E),
    nickname: Color(0xFF8CC5FA),
    body: Color(0xFFF1F5F9),
    systemNotice: Color(0xFFA3B3C6),
    actionLink: Color(0xFF66B8FF),
    selfBubbleFill: Color(0xFF1C3530),
    selfAccent: Color(0xFF9EE0D2),
    tabSelected: Color(0xFF7CC4FA),
    tabUnselected: Color(0xFFB3C0D1),
  );

  static const ChatPanelPalette light = ChatPanelPalette(
    surface: AppColors.lightCanvas,
    tabBarSurface: AppColors.lightSurface,
    composerBarSurface: AppColors.lightSurface,
    composerFieldSurface: AppColors.lightCanvas,
    divider: AppColors.lightDivider,
    bubbleFill: AppColors.lightSurface,
    bubbleBorder: AppColors.lightDivider,
    nickname: Color(0xFF325277),
    body: Color(0xFF222831),
    systemNotice: Color(0xFF48515D),
    actionLink: AppColors.lightAccent,
    selfBubbleFill: AppColors.lightSelected,
    selfAccent: Color(0xFF2B486B),
    tabSelected: AppColors.lightAccent,
    tabUnselected: AppColors.lightSecondaryText,
  );

  static ChatPanelPalette fromDark(bool isDark) => isDark ? dark : light;

  static ChatPanelPalette of(BuildContext context) =>
      fromDark(Theme.of(context).brightness == Brightness.dark);

  TextStyle nicknameStyle(double fontSize) => TextStyle(
        color: nickname,
        fontSize: fontSize,
        fontWeight: FontWeight.w500,
        height: 1.45,
      );

  TextStyle systemStyle(double fontSize) => TextStyle(
        color: systemNotice,
        fontSize: fontSize,
        fontWeight: FontWeight.w500,
        height: 1.45,
      );
}

class LiveMessageContent extends StatelessWidget {
  final bool isSelf;
  final String userName;
  final List<LiveMessagePart> parts;
  final double fontSize;
  final Color color;
  final TextStyle? labelStyle;
  final ImageProvider Function(LiveEmoticon) imageProvider;
  const LiveMessageContent(
      {super.key,
      required this.userName,
      required this.parts,
      required this.fontSize,
      required this.color,
      this.labelStyle,
      this.imageProvider = emoticonImageProvider,
      this.isSelf = false});

  @override
  Widget build(BuildContext context) {
    final palette = ChatPanelPalette.of(context);
    final displayName =
        userName.replaceAll(RegExp(r'[\r\n\t]+'), ' ').trim();
    final effectiveLabelStyle = (labelStyle ??
            TextStyle(
              color: palette.nickname,
              fontWeight: FontWeight.w500,
              height: 1.45,
            ))
        .copyWith(fontSize: fontSize);
    final effectiveHeight = effectiveLabelStyle.height ?? 1.45;
    final bodyFontSize = isSelf ? fontSize * 1.2 : fontSize;
    final bodyStyle = TextStyle(
      color: color,
      fontSize: bodyFontSize,
      fontWeight: isSelf ? FontWeight.w600 : null,
      height: effectiveHeight,
    );
    return Text.rich(TextSpan(
      text: isSelf || displayName.isEmpty ? null : '$displayName：',
      style: effectiveLabelStyle,
      children: [
        if (isSelf)
          TextSpan(
              text: displayName.isEmpty ? '我：' : '我 · $displayName：',
              style: TextStyle(
                color: palette.selfAccent,
                fontWeight: FontWeight.w600,
                height: effectiveHeight,
              )),
          for (final part in parts)
            if (part.emoticon case final LiveEmoticon image)
              WidgetSpan(
                  alignment: PlaceholderAlignment.middle,
                  child: Semantics(
                    label: part.text,
                    image: true,
                    child: Image(
                        image: imageProvider(image),
                        height: bodyFontSize * 1.3,
                        width: bodyFontSize * 1.3 * image.aspectRatio,
                        fit: BoxFit.contain,
                        // Keep the original label while loading and after decode/network
                        // errors; failed pictures must not erase the chat body.
                        frameBuilder: (context, child, frame, sync) =>
                            frame == null
                                ? Text(part.text, style: bodyStyle)
                                : child,
                        errorBuilder: (context, error, stack) =>
                            Text(part.text, style: bodyStyle)),
                  ))
            else
              TextSpan(text: part.text, style: bodyStyle),
        ],
      ));
  }

}

/// A static highlight: no timers, fades, scroll requests or duplicated messages.
class SelfChatHighlight extends StatelessWidget {
  const SelfChatHighlight({super.key, required this.child});
  final Widget child;

  static bool matches(
    String userName, {
    String ownNickname = const String.fromEnvironment('SELF_CHAT_NICKNAME'),
    Iterable<String> extraNicknames = const [],
  }) {
    if (userName.isEmpty) return false;
    if (ownNickname.isNotEmpty && userName == ownNickname) return true;
    return extraNicknames.any((name) => name.isNotEmpty && name == userName);
  }

  @override
  Widget build(BuildContext context) {
    final palette = ChatPanelPalette.of(context);
    return Align(
      alignment: Alignment.centerLeft,
      child: DecoratedBox(
        key: const ValueKey('self-chat-highlight'),
        decoration: BoxDecoration(
          color: palette.selfBubbleFill,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
          child: child,
        ),
      ),
    );
  }
}
