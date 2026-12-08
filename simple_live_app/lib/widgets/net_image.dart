import 'package:extended_image/extended_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:simple_live_app/widgets/async_cached_network_image_provider.dart';

class NetImage extends StatelessWidget {
  final String picUrl;
  final double? width;
  final double? height;
  final BoxFit? fit;
  final double borderRadius;
  final bool resizeToWidth;
  final int? cacheWidth;
  final bool asyncDiskCache;
  final ValueListenable<bool>? deferFetch;
  const NetImage(this.picUrl,
      {this.width,
      this.height,
      this.fit = BoxFit.cover,
      this.borderRadius = 0,
      this.resizeToWidth = false,
      this.cacheWidth,
      this.asyncDiskCache = false,
      this.deferFetch,
      Key? key})
      : super(key: key);

  @override
  Widget build(BuildContext context) {
    if (picUrl.isEmpty) {
      return Image.asset(
        'assets/images/logo.png',
        width: width,
        height: height,
      );
    }
    var pic = normalizeNetImageUrl(picUrl);
    if (cacheWidth != null && cacheWidth! > 0) {
      return _buildImage(pic, cacheWidth: cacheWidth);
    }
    if (resizeToWidth) {
      final ratio = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1;
      if (width != null && width!.isFinite && width! > 0) {
        final targetWidth = (width! * ratio).ceil().clamp(1, 1024).toInt();
        return _buildImage(pic, cacheWidth: targetWidth);
      }
      return LayoutBuilder(builder: (context, constraints) {
        final logicalWidth = constraints.maxWidth;
        final targetWidth = logicalWidth.isFinite && logicalWidth > 0
            ? (logicalWidth * ratio).ceil().clamp(1, 1024).toInt()
            : null;
        return _buildImage(pic, cacheWidth: targetWidth);
      });
    }
    return _buildImage(pic);
  }

  Widget _buildImage(String url, {int? cacheWidth}) {
    final radius =
        borderRadius > 0 ? BorderRadius.circular(borderRadius) : null;
    Widget? loadState(ExtendedImageState e) {
      if (e.extendedImageLoadState == LoadState.loading) {
        return const Icon(
          Icons.image,
          color: Colors.grey,
          size: 24,
        );
      }
      if (e.extendedImageLoadState == LoadState.failed) {
        return const Icon(
          Icons.broken_image,
          color: Colors.grey,
          size: 24,
        );
      }
      return null;
    }

    if (asyncDiskCache) {
      Widget wrapRadius(Widget child) =>
          radius != null ? ClipRRect(borderRadius: radius, child: child) : child;

      Widget buildActualImage() {
        // 走自建磁盘缓存时直接用 Image 渲染：ExtendedImage 会额外维护一套
        // 图片状态与手势，列表一次铺开上百个头像时这部分开销和状态泄漏
        // 都是纯负担，而它并不能解决解码/缓存层面的问题。
        return wrapRadius(
          Image(
            image: ExtendedResizeImage.resizeIfNeeded(
              provider: AsyncCachedNetworkImageProvider(url),
              cacheWidth: cacheWidth,
            ),
            fit: fit,
            height: height,
            width: width,
            gaplessPlayback: true,
            frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
              if (wasSynchronouslyLoaded || frame != null) return child;
              return const Icon(Icons.image, color: Colors.grey, size: 24);
            },
            errorBuilder: (context, error, stackTrace) => const Icon(
              Icons.broken_image,
              color: Colors.grey,
              size: 24,
            ),
          ),
        );
      }

      if (deferFetch != null &&
          deferFetch!.value &&
          !AsyncCachedNetworkImageProvider.isUrlWarmInMemory(url)) {
        return _DeferredNetImage(
          deferFetch: deferFetch!,
          placeholder: wrapRadius(
            SizedBox(
              width: width,
              height: height,
              child: const Center(
                child: Icon(Icons.image, color: Colors.grey, size: 24),
              ),
            ),
          ),
          builder: (_) => buildActualImage(),
        );
      }
      return buildActualImage();
    }
    return ExtendedImage.network(
      url,
      fit: fit,
      height: height,
      width: width,
      cacheWidth: cacheWidth,
      gaplessPlayback: true,
      shape: BoxShape.rectangle,
      borderRadius: radius,
      loadStateChanged: loadState,
    );
  }
}

class _DeferredNetImage extends StatefulWidget {
  const _DeferredNetImage({
    required this.deferFetch,
    required this.placeholder,
    required this.builder,
  });

  final ValueListenable<bool> deferFetch;
  final Widget placeholder;
  final WidgetBuilder builder;

  @override
  State<_DeferredNetImage> createState() => _DeferredNetImageState();
}

class _DeferredNetImageState extends State<_DeferredNetImage> {
  late bool _deferred;
  bool _listening = false;

  @override
  void initState() {
    super.initState();
    _deferred = widget.deferFetch.value;
    _syncListener();
  }

  @override
  void didUpdateWidget(covariant _DeferredNetImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.deferFetch, widget.deferFetch)) {
      if (_listening) {
        oldWidget.deferFetch.removeListener(_onDeferChanged);
        _listening = false;
      }
      if (_deferred) {
        _deferred = widget.deferFetch.value;
      }
      _syncListener();
    }
  }

  void _syncListener() {
    if (_deferred && !_listening) {
      widget.deferFetch.addListener(_onDeferChanged);
      _listening = true;
    }
  }

  void _onDeferChanged() {
    if (!mounted || widget.deferFetch.value) return;
    if (_listening) {
      widget.deferFetch.removeListener(_onDeferChanged);
      _listening = false;
    }
    setState(() => _deferred = false);
  }

  @override
  void dispose() {
    if (_listening) {
      widget.deferFetch.removeListener(_onDeferChanged);
      _listening = false;
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return _deferred ? widget.placeholder : widget.builder(context);
  }
}
