import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:messenger/features/chat/cached_media_image.dart';

/// فك الصور على جهاز ضعيف: الذاكرة بتتحسب بالبكسل الفعلي
/// (المقاس المنطقي × كثافة الشاشة)، مش بالأبعاد الأصلية للملف.
void main() {
  Future<int?> decode(WidgetTester tester, double? logical, double dpr) async {
    int? value;
    await tester.pumpWidget(
      MediaQuery(
        data: MediaQueryData(devicePixelRatio: dpr),
        child: Builder(
          builder: (context) {
            value = decodeCachePixels(context, logical);
            return const SizedBox.shrink();
          },
        ),
      ),
    );
    return value;
  }

  testWidgets('بكسل الفك = المقاس المعروض × كثافة الشاشة', (tester) async {
    expect(await decode(tester, 100, 2.0), 200);
    expect(await decode(tester, 100, 3.0), 300);
    expect(await decode(tester, 120, 2.75), 330);
  });

  testWidgets('مقاس مش معروف = من غير فك مسبق', (tester) async {
    expect(await decode(tester, null, 2.0), isNull);
    expect(await decode(tester, double.infinity, 2.0), isNull);
    expect(await decode(tester, 0, 2.0), isNull);
  });

  testWidgets('مش بيستخدم ×3 الثابت (السلوك القديم)', (tester) async {
    // 100dp على شاشة 2x = 200px، والقديم كان بيفكها 300px
    // = 2.25 ضعف الذاكرة لنفس الصورة.
    expect(await decode(tester, 100, 2.0), isNot(300));
  });
}
