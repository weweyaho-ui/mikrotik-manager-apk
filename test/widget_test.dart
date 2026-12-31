import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mikrotik_app/main.dart';

void main() {
  testWidgets('Login screen renders expected fields and connect button',
      (WidgetTester tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Login(),
        ),
      ),
    );

    expect(find.text('الاتصال بالراوتر'), findsOneWidget);
    expect(find.text('اتصال'), findsOneWidget);
    expect(find.text('تجهيز الراوتر (أول مرة)'), findsOneWidget);
  });
}
