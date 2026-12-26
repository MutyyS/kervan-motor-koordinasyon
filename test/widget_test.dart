import 'package:flutter_test/flutter_test.dart';
import 'package:motor_koordinasyon/main.dart';

void main() {
  testWidgets('App opens and shows group screen', (WidgetTester tester) async {
    await tester.pumpWidget(const MotorKoordinasyonApp());
    expect(find.text('Grup Durumu'), findsOneWidget);
    expect(find.text('Durum Bildir'), findsOneWidget);
  });
}

