# 全屏关注抽屉改用播放器内常驻浮层与异步头像缓存

`FullscreenFollowDrawerOverlay` 直接作为全屏播放器控制层内的常驻浮层按需挂载并在关闭后保留复用，零模糊硬件Alpha透明层渲染烟熏玻璃效果，同时所有关注头像统一使用 128px 解码档位与完全异步的磁盘缓存。

- **Status**: accepted
- **Considered Options**:
  1. 保留 `SmartDialog(useSystem: true)`（底层调用 `Navigator` `showDialog` 压入模态 `DialogRoute`）并在内部做分帧重建，头像继续走 `ExtendedNetworkImageProvider`。
  2. 使用 `BackdropFilter` 高斯模糊配合常规基于 `showDialog` 的路由弹窗。
  3. 播放器内常驻 `Offstage` + `TickerMode` 复用抽屉浮层、纯硬件透明渐变玻璃、以及共享 `kFollowAvatarCacheWidth = 128` 异步磁盘头像缓存（已采纳）。
- **Consequences**:
  - 脱离 `SmartDialog` / `DialogRoute` 后，重复打开不再压栈路由或冷重建整棵关注树，关闭后保活在 `Offstage` + `TickerMode(false)` 中（再次打开通过 `resetToken` 清搜索、置顶滚动并重置分类筛选）；返回手势与 `Escape` 关闭由直播间 `PopScope` 与键盘事件分发负责处理，切房、退全屏与控制器销毁时显式调用 `closeFollowDrawer()`。
  - `NetImage(asyncDiskCache: true, cacheWidth: 128)` 让主关注页与全屏抽屉共享同一内存 `ImageCache` 键，同时避免 `ExtendedNetworkImageProvider` 在首帧并发执行 `getTemporaryDirectory()` 与同步 `existsSync()` 阻塞动画线程。
