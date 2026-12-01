import 'package:flutter_test/flutter_test.dart';
import 'package:streets_tracker_mobile/main.dart';

void main() {
  testWidgets('StreetsTrackerApp renders navigation tabs', (WidgetTester tester) async {
    await tester.pumpWidget(const StreetsTrackerApp());

    expect(find.text('Activities'), findsOneWidget);
    expect(find.text('Street Check'), findsOneWidget);
    expect(find.text('Cities'), findsOneWidget);
  });
}
