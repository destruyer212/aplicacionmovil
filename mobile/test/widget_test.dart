import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/app.dart';

void main() {
  testWidgets('Muestra login con roles', (WidgetTester tester) async {
    await tester.pumpWidget(const TrackingApp());

    expect(find.text('Fleet Control'), findsOneWidget);
    expect(find.text('Administrador'), findsOneWidget);
    expect(find.text('Trabajador'), findsOneWidget);
  });
}
