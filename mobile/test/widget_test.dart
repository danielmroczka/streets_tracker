import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:streets_tracker_mobile/main.dart';
import 'package:streets_tracker_mobile/services/auth_service.dart';

void main() {
  setUp(() {
    AuthState.currentUser.value = const AuthUser(
      id: 1,
      username: 'tester',
      role: 'USER',
      enabled: true,
    );
  });

  tearDown(() {
    AuthState.currentUser.value = null;
  });
  testWidgets('StreetsTrackerApp renders mobile NavigationBar below 840px', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(420, 840);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const StreetsTrackerApp());

    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.byType(NavigationRail), findsNothing);
    expect(find.text('Activities'), findsOneWidget);
    expect(find.text('Street Check'), findsOneWidget);
    expect(find.text('Cities'), findsOneWidget);
    expect(find.text('More'), findsOneWidget);
  });

  testWidgets('StreetsTrackerApp renders desktop NavigationRail at 1280px', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const StreetsTrackerApp());

    expect(find.byType(NavigationRail), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
    expect(find.text('Activities'), findsOneWidget);
    expect(find.text('Cities'), findsOneWidget);
    expect(find.text('Street Check'), findsOneWidget);
    expect(find.text('Routes'), findsOneWidget);
    expect(find.text('LifeMap'), findsOneWidget);
    expect(find.text('Admin'), findsOneWidget);
  });
}
