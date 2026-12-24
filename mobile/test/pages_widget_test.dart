import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:streets_tracker_mobile/admin_page.dart';
import 'package:streets_tracker_mobile/main.dart';
import 'package:streets_tracker_mobile/route_planner_page.dart';
import 'package:streets_tracker_mobile/widgets/empty_state.dart';

void main() {
  testWidgets('EmptyStateView renders title, subtitle, and triggers action callback', (tester) async {
    var tapped = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: EmptyStateView(
            icon: Icons.directions_walk,
            title: 'No activities',
            subtitle: 'Upload GPX files to get started',
            actionLabel: 'Upload',
            onAction: () => tapped = true,
          ),
        ),
      ),
    );

    expect(find.text('No activities'), findsOneWidget);
    expect(find.text('Upload GPX files to get started'), findsOneWidget);
    await tester.tap(find.text('Upload'));
    expect(tapped, isTrue);
  });

  testWidgets('StreetCheckPage renders address search, arbitrary numeric radius, and map legend', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: StreetCheckPage()));

    expect(find.text('Street Check'), findsOneWidget);
    expect(find.text('500'), findsOneWidget);
    expect(find.text('Live Hunt'), findsOneWidget);
    expect(find.text('Check'), findsOneWidget);
    expect(find.text('Covered'), findsOneWidget);
    expect(find.text('Remaining'), findsOneWidget);
  });

  testWidgets('RoutePlannerPage renders Start/End fields, mode dropdown, numeric distance, and collapsible controls', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      const MaterialApp(
        home: RoutePlannerPage(apiBaseUrl: 'http://localhost:8080/api/v1'),
      ),
    );

    expect(find.text('Route Optimizer'), findsOneWidget);
    expect(find.text('Maximize completion'), findsOneWidget);
    expect(find.text('5.0'), findsOneWidget);
    expect(find.text('Calculate'), findsOneWidget);

    await tester.tap(find.byTooltip('Collapse controls (maximize map)'));
    await tester.pump();
    expect(find.text('Optimize'), findsNothing);
  });

  testWidgets('AdminPage renders Tasks, Runtime Parameters, and Release Notes tabs', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: AdminPage(apiBaseUrl: 'http://localhost:8080/api/v1'),
      ),
    );

    expect(find.text('Admin Panel'), findsOneWidget);
    expect(find.text('Tasks & Logs'), findsOneWidget);
    expect(find.text('Runtime Parameters'), findsOneWidget);
    expect(find.text('Release Notes'), findsOneWidget);
  });
}
