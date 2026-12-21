import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../chat/cached_media_image.dart';
import '../../theme/status_tokens.dart';
import '../../theme/app_theme.dart';

/// شكل حلقة الحالة.
enum StatusRingStyle {
  /// فيها حالات مش متشافة: قوس/أقواس بلون العلامة.
  unseen,

  /// كلها اتشافت: حلقة رفيعة رمادية.
  seen,

  /// صاحبها مكتوم عندي: حلقة متقطعة رمادية.
  muted,
}

/// حلقة الحالة + الأفاتار جواها.
///
/// المقاسات ثابتة في كل الحالات (64 صندوق خارجي / 54 أفاتار داخلي) عشان
/// الشريط ما يهزش لما حالة تتشاف. الرسم بـ CustomPainter مش بودجات متداخلة.
class StatusRing extends StatelessWidget {
  const StatusRing({
    super.key,
    required this.initial,
    required this.seed,
    required this.style,
    this.avatarUrl,
    this.avatarImage,
    this.size = 64,
    this.segmentCount = 1,
  });

  final String initial;

  /// أساس لون الأفاتار لما مفيش صورة (الاسم أو الـ id).
  final String seed;

  final StatusRingStyle style;

  /// صورة البروفايل: لينك http أو مسار جوه باكت الميديا.
  final String? avatarUrl;

  /// صورة جاهزة (للاختبارات واللقطات) — بتغلب [avatarUrl].
  final ImageProvider? avatarImage;

  /// القطر الخارجي للحلقة.
  final double size;

  /// عدد الحالات (بيتحول لأقواس في وضع «مش متشاف»).
  final int segmentCount;

  double get _avatarSize => size * (54 / 64);

  @override
  Widget build(BuildContext context) {
    final t = statusTokensOf(context);
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        alignment: Alignment.center,
        children: <Widget>[
          Positioned.fill(
            child: CustomPaint(
              painter: _RingPainter(
                style: style,
                segments: segmentCount,
                brand: t.brandPrimary,
                seen: t.ringSeen,
              ),
            ),
          ),
          SizedBox(
            width: _avatarSize,
            height: _avatarSize,
            child: ClipOval(
              child: DecoratedBox(
                // قاعدة صاحب المشروع: مفيش ألوان مشتقة من الاسم ولا حروف.
                // أي دايرة بلا صورة = دايرة رمادية + أيقونة شخص رمادية.
                decoration: BoxDecoration(
                  color: t.surfaceSubtle,
                  shape: BoxShape.circle,
                ),
                child: _AvatarContent(
                  initial: initial,
                  avatarUrl: avatarUrl,
                  avatarImage: avatarImage,
                  letterSize: size * (20 / 64),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _AvatarContent extends StatelessWidget {
  const _AvatarContent({
    required this.initial,
    required this.avatarUrl,
    required this.avatarImage,
    required this.letterSize,
  });

  final String initial;
  final String? avatarUrl;
  final ImageProvider? avatarImage;
  final double letterSize;

  @override
  Widget build(BuildContext context) {
    // زي واتساب: أيقونة شخص رمادية، مفيش حروف.
    final fallback = Center(
      child: Icon(
        Icons.person,
        size: letterSize * 1.4,
        color: context.colors.textSecondary,
      ),
    );

    final ready = avatarImage;
    if (ready != null) {
      return SizedBox.expand(child: Image(image: ready, fit: BoxFit.cover));
    }

    final url = (avatarUrl ?? '').trim();
    if (url.isEmpty) return fallback;

    // الصورة بتترسم في دايرة صغيرة: بنبعت مقاسها للفك بدل ما تتفك
    // بأبعادها الأصلية وتاخد ذاكرة على الفاضي.
    return SizedBox.expand(
      child: LayoutBuilder(
        builder: (context, ring) {
          final w = ring.maxWidth.isFinite ? ring.maxWidth : null;
          final h = ring.maxHeight.isFinite ? ring.maxHeight : null;
          if (url.startsWith('http')) {
            return Image.network(
              url,
              width: w,
              height: h,
              cacheWidth: decodeCachePixels(context, w),
              cacheHeight: decodeCachePixels(context, h),
              fit: BoxFit.cover,
              errorBuilder: (context, error, stack) => fallback,
            );
          }
          return CachedMediaImage(
            path: url,
            width: w,
            height: h,
            fit: BoxFit.cover,
            errorWidget: fallback,
          );
        },
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  const _RingPainter({
    required this.style,
    required this.segments,
    required this.brand,
    required this.seen,
  });

  final StatusRingStyle style;
  final int segments;
  final Color brand;
  final Color seen;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final stroke = style == StatusRingStyle.unseen ? 2.5 : 1.5;
    final radius = (size.width - stroke) / 2;
    final rect = Rect.fromCircle(center: center, radius: radius);

    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round
      ..color = style == StatusRingStyle.unseen ? brand : seen;

    switch (style) {
      case StatusRingStyle.seen:
        canvas.drawCircle(center, radius, paint);
        break;
      case StatusRingStyle.muted:
        _paintDashed(canvas, rect, paint, dash: 4, gap: 3);
        break;
      case StatusRingStyle.unseen:
        final count = segments.clamp(1, 8);
        if (count == 1) {
          canvas.drawCircle(center, radius, paint);
        } else {
          // قوس لكل حالة بزاوية فراغ 6° — الشكل بيقول «فيه كام حالة».
          const gapDeg = 6.0;
          final sweep = (360 - gapDeg * count) / count;
          var start = -90.0;
          for (var i = 0; i < count; i++) {
            canvas.drawArc(
              rect,
              start * math.pi / 180,
              sweep * math.pi / 180,
              false,
              paint,
            );
            start += sweep + gapDeg;
          }
        }
        break;
    }
  }

  void _paintDashed(Canvas canvas, Rect rect, Paint paint,
      {required double dash, required double gap}) {
    final circumference = 2 * math.pi * rect.width / 2;
    final step = dash + gap;
    var drawn = 0.0;
    while (drawn < circumference) {
      final startAngle = (drawn / circumference) * 2 * math.pi - math.pi / 2;
      final sweepAngle = (dash / circumference) * 2 * math.pi;
      canvas.drawArc(rect, startAngle, sweepAngle, false, paint);
      drawn += step;
    }
  }

  @override
  bool shouldRepaint(covariant _RingPainter old) =>
      old.style != style ||
      old.segments != segments ||
      old.brand != brand ||
      old.seen != seen;
}
