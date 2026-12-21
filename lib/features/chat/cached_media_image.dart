import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import '../../data/auto_download_settings.dart';
import '../../data/media_cache.dart';
import '../../data/media_service.dart';
import '../../data/media_download_preferences.dart';
import '../../theme/design_tokens.dart';

/// بُعد فك الترميز بالبكسل الفعلي = المقاس المنطقي المعروض × كثافة الشاشة.
///
/// صورة 200dp على شاشة 2x بتتفك 400px. من غير الحساب ده Flutter بيفك
/// الصورة بأبعادها الأصلية (4000px مثلًا = 48 ميجا للصورة الواحدة).
/// null معناها: المقاس مش معروف، فسيب Flutter يفك بأبعاده.
int? decodeCachePixels(BuildContext context, double? logical) {
  if (logical == null || !logical.isFinite || logical <= 0) return null;
  return (logical * MediaQuery.devicePixelRatioOf(context)).round();
}

/// صورة من كاش القرص.
///
/// أول مرة بتتنزّل، وبعدها بتفتح من الملف على الجهاز فورًا — حتى لو
/// التطبيق اتقفل وفتح، وحتى لو مفيش نت.
class CachedMediaImage extends StatefulWidget {
  const CachedMediaImage({
    super.key,
    required this.path,
    this.bucket,
    this.width,
    this.height,
    this.fit = BoxFit.cover,
    this.placeholder,
    this.errorWidget,
    this.onTap,
    this.kind = MediaKind.images,
    this.alwaysLoad = false,
    this.semanticLabel,
  });

  /// مسار الملف جوه باكت chat-media.
  final String path;

  /// الباكت لو معروف. null معناها: جرّب باكت المحادثات وبعده باكت
  /// الملصقات — الملصقات مسارها شكل مختلف بس نفس شكل الصورة.
  final String? bucket;
  final double? width;
  final double? height;
  final BoxFit fit;
  final Widget? placeholder;
  final Widget? errorWidget;
  final VoidCallback? onTap;

  /// نوع الميديا: بيحدّد إعداد التنزيل التلقائي اللي بيتطبّق.
  final MediaKind kind;

  /// المستخدم فتح الحاجة بنفسه (معرض الملصقات مثلًا): تحميل صريح،
  /// مش تنزيل تلقائي، فبيتعدّى الإعداد.
  final bool alwaysLoad;

  /// اسم الصورة لقارئ الشاشة. null = صورة ديكور، مش بتتعلن.
  final String? semanticLabel;

  @override
  State<CachedMediaImage> createState() => _CachedMediaImageState();
}

class _CachedMediaImageState extends State<CachedMediaImage> {
  Future<Object?>? _future;

  /// على الويب الصورة بتترسم من لينك موقّع، واللينك بيتغير كل ما نطلبه.
  /// والمفتاح اللي Flutter بيستخدمه للصورة هو اللينك نفسه — فلينك جديد =
  /// صورة جديدة = spinner وفلicker وتنزيل تاني لنفس الملف. بنحتفظ باللينك
  /// لكل مسار لحد ما يقرب يموت، فالمفتاح يفضل ثابت.
  static final Map<String, _WebUrl> _webUrls = <String, _WebUrl>{};

  static String _webKey(String path, String? bucket) =>
      bucket == null ? path : '$bucket|$path';

  Future<String?> _webUrl(String path, String? bucket) async {
    final key = _webKey(path, bucket);
    final cached = _webUrls[key];
    if (cached != null && cached.expiresAt.isAfter(DateTime.now())) {
      return cached.url;
    }
    final url = await MediaService.instance.signedUrl(path, bucketId: bucket);
    if (url != null) {
      // 15 دقيقة صلاحية اللينك؛ بنستخدم 10 عشان ما نوصلش للحظة الموت.
      _webUrls[key] = _WebUrl(url, DateTime.now().add(const Duration(minutes: 10))); // design-lint: ok (مؤقت أو مهلة، مش حركة)
    }
    return url;
  }

  // Stickers are part of the existing sticker picker, not message attachments.
  Future<Object?> _load({bool manual = false}) async {
    final path = widget.path;
    final bucket = widget.bucket;
    final cache = MediaCache.instance;
    if (!manual && !widget.alwaysLoad) {
      if (!kIsWeb) {
        final cached = await cache.lookup(path, bucketId: bucket);
        if (cached != null) return cached;
      }
      if (!await MediaDownloadPreferences.instance.permits(widget.kind)) {
        throw const _DownloadOnTap();
      }
    }
    if (kIsWeb) return _webUrl(path, bucket);
    return cache.get(path, bucketId: bucket);
  }

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  @override
  void didUpdateWidget(CachedMediaImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.path != widget.path || oldWidget.bucket != widget.bucket) {
      _future = _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Object?>(
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.error is _DownloadOnTap) {
          return SizedBox(
            width: widget.width,
            height: widget.height ?? 92,
            child: Center(
                child: TextButton.icon(
              icon: const Icon(Icons.download_outlined),
              label: const Text('نزّل'),
              // على الفقاعة الخضراء الفاتحة لون الزر الافتراضي (أخضر على
              // أخضر) تباينه ضعيف — بنستخدم لون النص الأساسي للفقاعة.
              style: TextButton.styleFrom(
                foregroundColor: context.colors.bubbleIncomingText,
              ),
              onPressed: () => setState(() => _future = _load(manual: true)),
            )),
          );
        }
        final source = snapshot.data;
        if (source == null) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return widget.placeholder ??
                SizedBox(
                  width: widget.width,
                  height: widget.height,
                  child: const Center(
                    child: SizedBox(
                      height: 20,
                      width: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  ),
                );
          }
          return widget.errorWidget ??
              SizedBox(
                width: widget.width,
                height: widget.height,
                child: const Center(child: Icon(Icons.broken_image_outlined)),
              );
        }
        Widget broken(BuildContext context, Object error, StackTrace? stack) =>
            widget.errorWidget ??
            SizedBox(
              width: widget.width,
              height: widget.height,
              child: const Center(child: Icon(Icons.broken_image_outlined)),
            );
        final Widget image = source is String
            ? Image.network(source,
                semanticLabel: widget.semanticLabel,
                width: widget.width,
                height: widget.height,
                fit: widget.fit,
                // من غير cacheWidth الصورة بتتفك بأبعادها الأصلية على الويب
                // (صورة 4000px عشان تتعرض في 200px) = ذاكرة وGPU على الفاضي.
                cacheWidth: _decodeWidth(context),
                cacheHeight: _decodeHeight(context),
                // على الويب Flutter بيقرا بايتات الصورة بـfetch، وB2 مش
                // راجع `Access-Control-Allow-Origin`، فالقراءة بتفشل
                // والمصغرة بتقع على errorWidget رغم إن الرابط 200. الاستراتيجية
                // دي بترسم <img> عادي (مش محتاج CORS) لما الفشل ده يحصل.
                webHtmlElementStrategy: WebHtmlElementStrategy.fallback,
                errorBuilder: (context, error, stack) {
                  // بنسجّل السبب بدل ما الفشل يعدي صامت.
                  debugPrint(
                    'media image failed: ${source.split('?').first} → $error',
                  );
                  return broken(context, error, stack);
                })
            : Image.file(source as File,
                semanticLabel: widget.semanticLabel,
                width: widget.width,
                height: widget.height,
                fit: widget.fit,
                errorBuilder: broken,
                // نفس حساب فرع الشبكة: المقاس المعروض × كثافة الشاشة.
                // قبل كده كان ×3 ثابت، فصورة 200dp على شاشة 2x بتتفك
                // 600px بدل 400px = 2.25 ضعف الذاكرة، والارتفاع كان
                // من غير سقف خالص.
                cacheWidth: _decodeWidth(context),
                cacheHeight: _decodeHeight(context));
        if (widget.onTap == null) return image;
        return GestureDetector(onTap: widget.onTap, child: image);
      },
    );
  }

  /// بُعد فك الترميز = المقاس المعروض × كثافة الشاشة، وبس.
  int? _decodeWidth(BuildContext context) =>
      decodeCachePixels(context, widget.width);

  int? _decodeHeight(BuildContext context) =>
      decodeCachePixels(context, widget.height);
}

class _DownloadOnTap implements Exception {
  const _DownloadOnTap();
}

/// لينك موقّع محفوظ على الويب مع وقت انتهائه.
class _WebUrl {
  const _WebUrl(this.url, this.expiresAt);

  final String url;
  final DateTime expiresAt;
}
