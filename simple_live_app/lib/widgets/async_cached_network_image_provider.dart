import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data' show BytesBuilder;
import 'dart:ui' as ui show Codec, ImmutableBuffer;

import 'package:crypto/crypto.dart';
import 'package:extended_image/extended_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// 关注列表与全屏关注抽屉共用的统一头像解码宽度，保证 100% 共享内存 ImageCache。
const int kFollowAvatarCacheWidth = 128;

/// 磁盘缓存版本前缀。
///
/// 旧版本的缓存文件名是裸 md5，写入不是原子的：进程被系统杀掉或两个
/// ImageProvider 同时写同一个文件时，磁盘上会留下**截断的 JPEG/WebP**。
/// 这种半截数据并不是 "解码失败"，解码器会照常吐出一张图，未解码的扫描行
/// 停留在未初始化的显存/内存里——就是用户看到的彩色横条"花屏"，而且它永久
/// 留在缓存目录里，重装、重启都不消失。
///
/// 换一个命名空间，旧的可疑文件直接被忽略，用户不需要清数据。
const String _kCacheNamespace = 'img3';

/// 单张图片的最大下载体积。头像、封面都在这个量级之内，超大文件基本可以
/// 判定为异常响应，继续读下去只会把内存打满然后被系统杀掉。
const int _kMaxImageBytes = 24 * 1024 * 1024;

/// 同时进行的网络下载上限。关注列表一次会挂上几十上百个头像，不限流的话
/// 会瞬间堆出上百条连接和解码任务，主线程卡死之后就是 ANR 强杀。
const int _kMaxConcurrentDownloads = 4;
const Duration _kImageResponseTimeout = Duration(seconds: 8);
const Duration _kImageBodyTimeout = Duration(seconds: 12);

/// 缓存文件最小长度：比任何图片头都短的只可能是写坏的残片。
const int _kMinImageBytes = 32;

String normalizeNetImageUrl(String url) {
  if (url.startsWith('//')) {
    return 'https:$url';
  }
  return url;
}

/// 完全异步的磁盘 + 网络图片提供器，避免 UI 线程执行 getTemporaryDirectory 或 existsSync/statSync。
///
/// 关键约束（都是踩过的坑）：
/// * 同一 URL 只允许一个在途下载，避免重复请求和并发写同一个缓存文件；
/// * 缓存写入先落 `.part` 再 rename，读取方永远看不到写了一半的文件；
/// * 读回来的字节先校验图片头，再交给解码器；解码失败就删掉该条目，
///   下一次会重新拉取，而不是把坏图永久留在磁盘上；
/// * 并发下载限流，避免列表一次性铺开时把网络与内存打爆。
class AsyncCachedNetworkImageProvider
    extends ImageProvider<AsyncCachedNetworkImageProvider> {
  final String url;
  final double scale;

  const AsyncCachedNetworkImageProvider(
    this.url, {
    this.scale = 1.0,
  });

  static final HttpClient _httpClient = HttpClient()
    ..connectionTimeout = const Duration(seconds: 8)
    ..autoUncompress = true;

  static Future<Directory>? _cacheDirFuture;

  /// 在途请求：同一 URL 的并发调用共享同一份字节。
  static final Map<String, Future<Uint8List>> _inflight =
      <String, Future<Uint8List>>{};

  /// 磁盘图片缓存最大空间预算（160 MB）
  static const int maxDiskCacheBytes = 160 * 1024 * 1024;

  /// 磁盘图片缓存最大保留时间（14 天）
  static const Duration maxDiskCacheAge = Duration(days: 14);

  /// 磁盘缓存写入计数，每 25 次触发一次异步容量裁剪。
  static int _writesSincePrune = 0;
  static Future<void>? _pruneFuture;

  /// 下载信号量，限制同时在跑的连接数。
  static int _activeDownloads = 0;
  static final List<Completer<void>> _downloadQueue = <Completer<void>>[];

  /// 已成功解码进入内存的图片 URL 集合（有界 LRU），用于在抽屉滑入时区分
  /// “可立即直出的已缓存头像”与“需延后到动画结束后再发起异步拉取的新头像”。
  static const int _kMaxTrackedMemoryUrls = 500;
  static final LinkedHashSet<String> _decodedInMemory = LinkedHashSet<String>();

  static bool isUrlWarmInMemory(String rawUrl) {
    final normalized = normalizeNetImageUrl(rawUrl);
    return normalized.isNotEmpty && _decodedInMemory.contains(normalized);
  }

  static void _markUrlWarmInMemory(String normalizedUrl) {
    if (normalizedUrl.isEmpty) return;
    _decodedInMemory.remove(normalizedUrl);
    _decodedInMemory.add(normalizedUrl);
    if (_decodedInMemory.length > _kMaxTrackedMemoryUrls) {
      _decodedInMemory.remove(_decodedInMemory.first);
    }
  }

  static void clearMemoryWarmTracking() {
    _decodedInMemory.clear();
  }

  static Future<Directory?> _resolveCacheDir() {
    return _cacheDirFuture ??= () async {
      final tmp = await getTemporaryDirectory();
      final dir = Directory(p.join(tmp.path, cacheImageFolderName));
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      unawaited(_pruneLegacyEntries(dir).then((_) => pruneDiskCache(directory: dir)));
      return dir;
    }()
        .catchError((Object _) {
      _cacheDirFuture = null;
      throw StateError('Failed to resolve cache directory');
    });
  }

  /// 计算当前磁盘图片缓存总字节数。
  static Future<int> computeDiskCacheSize({Directory? directory}) async {
    try {
      final dir = directory ?? await _resolveCacheDir();
      if (dir == null || !await dir.exists()) return 0;
      var total = 0;
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is! File) continue;
        try {
          total += await entity.length();
        } catch (_) {}
      }
      return total;
    } catch (_) {
      return 0;
    }
  }

  /// 清空磁盘图片缓存，返回释放的字节数。
  static Future<int> clearDiskCache({Directory? directory}) async {
    try {
      final dir = directory ?? await _resolveCacheDir();
      if (dir == null || !await dir.exists()) return 0;
      var freed = 0;
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is! File) continue;
        final name = p.basename(entity.path);
        if (name.contains('.part')) continue;
        try {
          freed += await entity.length();
          await entity.delete();
        } catch (_) {}
      }
      return freed;
    } catch (_) {
      return 0;
    }
  }

  /// 按最近使用时间与总体积预算裁剪磁盘图片缓存。
  static Future<void> pruneDiskCache({
    Directory? directory,
    int maxBytes = maxDiskCacheBytes,
    Duration maxAge = maxDiskCacheAge,
    DateTime Function()? now,
  }) {
    if (_pruneFuture != null && directory == null) {
      return _pruneFuture!;
    }
    final task = _runPruneDiskCache(
      directory: directory,
      maxBytes: maxBytes,
      maxAge: maxAge,
      now: now ?? DateTime.now,
    );
    if (directory == null) {
      _pruneFuture = task.whenComplete(() => _pruneFuture = null);
      return _pruneFuture!;
    }
    return task;
  }

  static Future<void> _runPruneDiskCache({
    Directory? directory,
    required int maxBytes,
    required Duration maxAge,
    required DateTime Function() now,
  }) async {
    try {
      final dir = directory ?? await _resolveCacheDir();
      if (dir == null || !await dir.exists()) return;
      final cutoff = now().subtract(maxAge);
      final entries = <({File file, DateTime modified, int size})>[];
      var totalBytes = 0;

      await for (final entity in dir.list(followLinks: false)) {
        if (entity is! File) continue;
        final name = p.basename(entity.path);
        if (name.contains('.part')) continue;
        try {
          final stat = await entity.stat();
          if (stat.modified.isBefore(cutoff)) {
            await entity.delete();
            continue;
          }
          totalBytes += stat.size;
          entries.add((file: entity, modified: stat.modified, size: stat.size));
        } catch (_) {}
      }

      if (totalBytes <= maxBytes) return;
      entries.sort((a, b) => a.modified.compareTo(b.modified));
      for (final entry in entries) {
        if (totalBytes <= maxBytes) break;
        try {
          await entry.file.delete();
          totalBytes -= entry.size;
        } catch (_) {}
      }
    } catch (_) {}
  }

  /// 清掉旧命名空间（裸 md5）的缓存条目。
  ///
  /// 这些文件里就混着当年写坏的那些"花屏源"，既然已经不再读取，就不要继续
  /// 占用户的存储空间。新命名空间的条目以 `img3_` 开头，不受影响。
  static Future<void> _pruneLegacyEntries(Directory dir) async {
    try {
      await for (final entity in dir.list()) {
        if (entity is! File) continue;
        final name = p.basename(entity.path);
        final isLegacyMd5 =
            name.length == 32 && RegExp(r'^[0-9a-f]{32}$').hasMatch(name);
        if (!isLegacyMd5) continue;
        try {
          await entity.delete();
        } catch (_) {}
      }
    } catch (_) {}
  }

  static Future<File?> _cacheFile(String url) async {
    try {
      final cacheDir = await _resolveCacheDir();
      if (cacheDir == null) return null;
      final key = md5.convert(utf8.encode(url)).toString();
      return File(p.join(cacheDir.path, '${_kCacheNamespace}_$key'));
    } catch (_) {
      return null;
    }
  }

  static Future<void> _acquireDownloadSlot() {
    if (_activeDownloads < _kMaxConcurrentDownloads) {
      _activeDownloads++;
      return Future<void>.value();
    }
    final completer = Completer<void>();
    _downloadQueue.add(completer);
    return completer.future;
  }

  static void _releaseDownloadSlot() {
    if (_downloadQueue.isNotEmpty) {
      // 名额直接转交，不先归还再竞争，保证并发数不会瞬间冲高。
      _downloadQueue.removeAt(0).complete();
      return;
    }
    if (_activeDownloads > 0) _activeDownloads--;
  }

  /// 读取磁盘缓存，遇到残缺条目直接删除并返回 null。
  static Future<Uint8List?> _readCache(File file) async {
    try {
      final handle = await file.open();
      final Uint8List bytes;
      try {
        final size = await handle.length();
        bytes = size > _kMaxImageBytes ? Uint8List(0) : await handle.read(size);
      } finally {
        await handle.close();
      }
      if (!looksLikeImageBytes(bytes)) {
        // 截断的、空的、或根本不是图片的内容：清掉，别让它一直恶心解码器。
        unawaited(file.delete().catchError((_) => file));
        return null;
      }
      return bytes;
    } catch (_) {
      return null;
    }
  }

  /// 同一 URL 只跑一次下载，其它调用者共享结果。
  static Future<Uint8List> _loadBytes(
    String url,
    StreamController<ImageChunkEvent> chunkEvents,
  ) {
    final existing = _inflight[url];
    if (existing != null) return existing;
    final future = _download(url, chunkEvents);
    _inflight[url] = future;
    return future.whenComplete(() {
      if (identical(_inflight[url], future)) _inflight.remove(url);
    });
  }

  static Future<Uint8List> _download(
    String url,
    StreamController<ImageChunkEvent> chunkEvents,
  ) async {
    await _acquireDownloadSlot();
    try {
      var resolved = Uri.base.resolve(url);
      final headerWatch = Stopwatch()..start();
      for (var redirects = 0;; redirects++) {
        final remaining = _kImageResponseTimeout - headerWatch.elapsed;
        if (remaining <= Duration.zero) {
          throw TimeoutException(
              'Waiting for image response', _kImageResponseTimeout);
        }
        final connecting = _httpClient.getUrl(resolved);
        final request = await connecting.timeout(
          remaining,
          onTimeout: () {
            final error = TimeoutException(
                'Connecting to image server', _kImageResponseTimeout);
            unawaited(connecting.then<void>((lateRequest) {
              unawaited(lateRequest.done
                  .then<void>((_) {}, onError: (Object _, StackTrace __) {}));
              lateRequest.abort(error);
            }, onError: (Object _, StackTrace __) {}));
            throw error;
          },
        );
        // dart:io 自动重定向会先读完整个响应体，异常 CDN 可一直不结束响应。
        request.followRedirects = false;
        final response = await request.close().timeout(
          _kImageResponseTimeout - headerWatch.elapsed,
          onTimeout: () {
            final error = TimeoutException(
                'Waiting for image headers', _kImageResponseTimeout);
            request.abort(error);
            throw error;
          },
        );
        final body = StreamIterator(response);
        try {
          if (response.isRedirect) {
            final location = response.headers.value(HttpHeaders.locationHeader);
            if (redirects >= request.maxRedirects || location == null) {
              throw StateError('Invalid image redirect for $url');
            }
            resolved = resolved.resolve(location);
            continue;
          }
          if (response.statusCode != HttpStatus.ok) {
            throw StateError('HTTP ${response.statusCode} loading image $url');
          }
          final declared = response.contentLength;
          if (declared > _kMaxImageBytes) {
            throw StateError('Image too large ($declared bytes) for $url');
          }
          final expected = declared >= 0 &&
                  response.compressionState !=
                      HttpClientResponseCompressionState.decompressed
              ? declared
              : null;
          final bytes = BytesBuilder(copy: false);
          final bodyWatch = Stopwatch()..start();
          while (await body
              .moveNext()
              .timeout(_kImageBodyTimeout - bodyWatch.elapsed)) {
            final chunk = body.current;
            if (bytes.length + chunk.length > _kMaxImageBytes) {
              throw StateError('Image exceeds size limit for $url');
            }
            bytes.add(chunk);
            chunkEvents.add(
              ImageChunkEvent(
                cumulativeBytesLoaded: bytes.length,
                expectedTotalBytes: expected,
              ),
            );
          }
          if (bytes.isEmpty) {
            throw StateError('Empty image response for $url');
          }
          return bytes.takeBytes();
        } finally {
          // StreamIterator 不会订阅未读过的响应，先挂上监听再取消。
          if (response.statusCode != HttpStatus.ok ||
              response.contentLength > _kMaxImageBytes) {
            await response.listen(null).cancel();
          } else {
            await body.cancel();
          }
        }
      }
    } finally {
      _releaseDownloadSlot();
    }
  }

  @override
  Future<AsyncCachedNetworkImageProvider> obtainKey(
    ImageConfiguration configuration,
  ) {
    return SynchronousFuture<AsyncCachedNetworkImageProvider>(this);
  }

  @override
  ImageStreamCompleter loadImage(
    AsyncCachedNetworkImageProvider key,
    ImageDecoderCallback decode,
  ) {
    final chunkEvents = StreamController<ImageChunkEvent>();
    return MultiFrameImageStreamCompleter(
      codec: _loadAsync(key, chunkEvents, decode),
      scale: key.scale,
      chunkEvents: chunkEvents.stream,
      debugLabel: key.url,
      informationCollector: () => <DiagnosticsNode>[
        DiagnosticsProperty<ImageProvider>('Image provider', this),
        DiagnosticsProperty<AsyncCachedNetworkImageProvider>('Image key', key),
      ],
    );
  }

  Future<ui.Codec> _loadAsync(
    AsyncCachedNetworkImageProvider key,
    StreamController<ImageChunkEvent> chunkEvents,
    ImageDecoderCallback decode,
  ) async {
    try {
      final cacheFile = await _cacheFile(key.url);
      if (cacheFile != null) {
        final cached = await _readCache(cacheFile);
        if (cached != null) {
          final codec = await _tryDecode(cached, decode);
          if (codec != null) {
            _touchCacheTimestamp(cacheFile);
            _markUrlWarmInMemory(key.url);
            return codec;
          }
          // 能通过头部校验但解不出来（半截的渐进式 JPEG 就是这样）：
          // 删掉条目重新拉取，绝不把坏图返回给渲染层。
          try {
            await cacheFile.delete();
          } catch (_) {}
        }
      }

      final bytes = await _loadBytes(key.url, chunkEvents);
      if (!looksLikeImageBytes(bytes)) {
        throw StateError('Unsupported image payload for ${key.url}');
      }
      final codec = await _tryDecode(bytes, decode);
      if (codec == null) {
        throw StateError('Failed to decode image ${key.url}');
      }
      _markUrlWarmInMemory(key.url);
      if (cacheFile != null) {
        unawaited(
          writeImageCacheAtomically(cacheFile, bytes).then((_) {
            _writesSincePrune++;
            if (_writesSincePrune >= 25) {
              _writesSincePrune = 0;
              return pruneDiskCache();
            }
          }),
        );
      }
      return codec;
    } finally {
      if (!chunkEvents.isClosed) {
        unawaited(chunkEvents.close());
      }
    }
  }

  static void _touchCacheTimestamp(File file) {
    unawaited(
      file
          .stat()
          .then((stat) {
            final now = DateTime.now();
            if (now.difference(stat.modified) >= const Duration(hours: 24)) {
              return file.setLastModified(now);
            }
          })
          .catchError((Object _) => file),
    );
  }

  Future<ui.Codec?> _tryDecode(
    Uint8List bytes,
    ImageDecoderCallback decode,
  ) async {
    try {
      final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      return await decode(buffer);
    } catch (_) {
      return null;
    }
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is AsyncCachedNetworkImageProvider &&
        other.url == url &&
        other.scale == scale;
  }

  @override
  int get hashCode => Object.hash(url, scale);

  @override
  String toString() =>
      '${objectRuntimeType(this, 'AsyncCachedNetworkImageProvider')}("$url", scale: $scale)';
}

/// 构造统一 128px 档位解码的关注头像 ImageProvider。
ImageProvider<Object> buildFollowAvatarImageProvider(String rawUrl) {
  return ExtendedResizeImage.resizeIfNeeded(
    provider: AsyncCachedNetworkImageProvider(normalizeNetImageUrl(rawUrl)),
    cacheWidth: kFollowAvatarCacheWidth,
  );
}

/// 进房起播稳定后的空闲阶段分批轻预热关注头像，不抢占首帧或播放器起播资源。
Future<void> prewarmFollowAvatars(
  BuildContext context,
  Iterable<String> urls, {
  int limit = 12,
  int batchSize = 3,
  Duration batchGap = const Duration(milliseconds: 80),
}) async {
  final uniqueUrls = <String>[];
  final seen = <String>{};
  for (final raw in urls) {
    if (raw.isEmpty) continue;
    final normalized = normalizeNetImageUrl(raw);
    if (normalized.isEmpty || !seen.add(normalized)) continue;
    uniqueUrls.add(normalized);
    if (uniqueUrls.length >= limit) break;
  }
  if (uniqueUrls.isEmpty) return;

  for (var i = 0; i < uniqueUrls.length; i += batchSize) {
    if (!context.mounted) return;
    final end =
        (i + batchSize < uniqueUrls.length) ? i + batchSize : uniqueUrls.length;
    final batch = <Future<void>>[];
    for (var j = i; j < end; j++) {
      batch.add(
        precacheImage(
          buildFollowAvatarImageProvider(uniqueUrls[j]),
          context,
        ).catchError((Object _) {}),
      );
    }
    await Future.wait(batch);
    if (end < uniqueUrls.length) {
      await Future<void>.delayed(batchGap);
    }
  }
}

/// 是否为可交给解码器的图片字节。
///
/// 只做头部嗅探，成本接近零；挡住的是最坏的一类东西——半截文件、空响应、
/// 以及把 HTML 错误页当图片返回的 CDN。
bool looksLikeImageBytes(Uint8List bytes) {
  if (bytes.length < _kMinImageBytes) return false;
  bool at(int index, List<int> pattern) {
    if (index + pattern.length > bytes.length) return false;
    for (var i = 0; i < pattern.length; i++) {
      if (bytes[index + i] != pattern[i]) return false;
    }
    return true;
  }

  if (at(0, const [0xFF, 0xD8, 0xFF])) return true; // jpeg
  if (at(0, const [0x89, 0x50, 0x4E, 0x47])) return true; // png
  if (at(0, const [0x47, 0x49, 0x46, 0x38])) return true; // gif
  if (at(0, const [0x42, 0x4D])) return true; // bmp
  if (at(0, const [0x00, 0x00, 0x01, 0x00])) return true; // ico
  if (at(0, const [0x52, 0x49, 0x46, 0x46]) &&
      at(8, const [0x57, 0x45, 0x42, 0x50])) {
    return true; // webp
  }
  if (at(4, const [0x66, 0x74, 0x79, 0x70])) return true; // heic/avif
  return false;
}

/// 原子写缓存：先写 `.part`，再 rename 顶替。
///
/// 非原子写会留下截断文件（进程被杀、两个请求同时写同一个路径），
/// 读取方拿到半截数据后解码器照样出图，但未解码的扫描行是未初始化内存，
/// 表现为彩色横条。这里保证读取方只会看到完整文件或看不到文件。
Future<void> writeImageCacheAtomically(File file, Uint8List bytes) async {
  // 临时文件名必须唯一：两个并发写入共用同一个 `.part` 时，先完成的一方
  // rename 走了，另一方再去 rename 就会失败，最坏情况下连正式文件都被删掉。
  final tmp = File('${file.path}.part${_tmpSequence++}');
  try {
    await tmp.writeAsBytes(bytes, flush: true);
  } catch (_) {
    try {
      if (await tmp.exists()) await tmp.delete();
    } catch (_) {}
    return;
  }

  try {
    await tmp.rename(file.path);
    return;
  } on FileSystemException {
    // Windows / 部分文件系统不允许 rename 覆盖已有文件：删掉旧的再试一次。
  }

  try {
    if (await tmp.exists()) {
      if (await file.exists()) await file.delete();
      await tmp.rename(file.path);
    }
  } catch (_) {
    // 目标被另一个写入方抢先落盘且内容等价，这里放弃即可。
  } finally {
    try {
      if (await tmp.exists()) await tmp.delete();
    } catch (_) {}
  }
}

int _tmpSequence = 0;
