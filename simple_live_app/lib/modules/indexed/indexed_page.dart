import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:simple_live_app/app/app_style.dart';
import 'package:simple_live_app/services/network_status_service.dart';
import 'package:simple_live_app/widgets/app_top_bar.dart';
import 'package:simple_live_app/widgets/windows_window_chrome.dart';

import 'indexed_controller.dart';

class IndexedPage extends GetView<IndexedController> {
  const IndexedPage({Key? key}) : super(key: key);

  Widget _buildOfflineBanner(BuildContext context) {
    if (!Get.isRegistered<NetworkStatusService>()) {
      return const SizedBox.shrink();
    }
    return Obx(() {
      if (!NetworkStatusService.instance.isOffline.value) {
        return const SizedBox.shrink();
      }
      final scheme = Theme.of(context).colorScheme;
      final topPadding = MediaQuery.paddingOf(context).top;
      return Material(
        color: scheme.errorContainer,
        child: Padding(
          padding: EdgeInsets.fromLTRB(12, topPadding > 0 ? 4 : 6, 12, 6),
          child: Row(
            children: [
              Icon(
                Icons.wifi_off_rounded,
                size: 16,
                color: scheme.onErrorContainer,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '当前网络不可用，部分内容为本地缓存',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    color: scheme.onErrorContainer,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final hasCaption = WindowsWindowChrome.enabledOf(context);
    return OrientationBuilder(
      builder: (context, orientation) {
        final rail = Obx(
          () => NavigationRail(
            selectedIndex: controller.index.value,
            onDestinationSelected: controller.setIndex,
            labelType: NavigationRailLabelType.none,
            destinations: controller.items
                .map(
                  (item) => NavigationRailDestination(
                    icon: Icon(item.iconData),
                    label: Text(item.title),
                    padding: AppStyle.edgeInsetsV8,
                  ),
                )
                .toList(),
          ),
        );
        return Scaffold(
          body: Row(
            children: [
              Visibility(
                visible: orientation == Orientation.landscape,
                child: hasCaption
                    ? SizedBox(
                        width: Theme.of(context).navigationRailTheme.minWidth ?? 72,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            ColoredBox(
                              color: Theme.of(context)
                                      .navigationRailTheme
                                      .backgroundColor ??
                                  Theme.of(context)
                                      .colorScheme
                                      .surfaceContainer,
                              child: const SizedBox(
                                height: WindowsWindowChrome.height,
                                child: WindowDragArea(),
                              ),
                            ),
                            Expanded(child: rail),
                          ],
                        ),
                      )
                    : rail,
              ),
              Expanded(
                child: Column(
                  children: [
                    if (!hasCaption) _buildOfflineBanner(context),
                    Expanded(
                      child: Obx(
                        () => Container(
                          decoration: BoxDecoration(
                            border: Border(
                              left: orientation == Orientation.landscape &&
                                      !hasCaption
                                  ? BorderSide(
                                      color: Theme.of(context).dividerColor,
                                      width: 1,
                                    )
                                  : BorderSide.none,
                            ),
                          ),
                          child: IndexedStack(
                            index: controller.index.value,
                            children: controller.pages,
                          ),
                        ),
                      ),
                    ),
                    if (hasCaption) _buildOfflineBanner(context),
                  ],
                ),
              ),
            ],
          ),
          bottomNavigationBar: Visibility(
            visible: orientation == Orientation.portrait,
            child: Obx(
              () => NavigationBar(
                selectedIndex: controller.index.value,
                onDestinationSelected: (i) {
                  if ((Platform.isAndroid || Platform.isIOS) &&
                      controller.index.value != i) {
                    HapticFeedback.selectionClick();
                  }
                  controller.setIndex(i);
                },
                height: 62,
                labelBehavior:
                    NavigationDestinationLabelBehavior.onlyShowSelected,
                destinations: controller.items
                    .map(
                      (item) => NavigationDestination(
                        icon: Icon(item.iconData),
                        label: item.title,
                      ),
                    )
                    .toList(),
              ),
            ),
          ),
        );
      },
    );
  }
}
