import 'package:extended_image/extended_image.dart';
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
  const NetImage(this.picUrl,
      {this.width,
      this.height,
      this.fit = BoxFit.cover,
      this.borderRadius = 0,
      this.resizeToWidth = false,
      this.cacheWidth,
      this.asyncDiskCache = false,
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
      // 走自建磁盘缓存时直接用 Image 渲染：ExtendedImage 会额外维护一套
      // 图片状态与手势，列表一次铺开上百个头像时这部分开销和状态泄漏
      // 都是纯负担，而它并不能解决解码/缓存层面的问题。
      Widget image = Image(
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
      );
      if (radius != null) {
        image = ClipRRect(borderRadius: radius, child: image);
      }
      return image;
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
