// Basic widget test for minimal Record screen.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_app/main.dart';

void main() {
  testWidgets('Minimal Record screen UI elements present', (
    WidgetTester tester,
  ) async {
    // Build the app and trigger a frame.
    await tester.pumpWidget(const RecorderApp());

    // Check for the "Record" app bar title.
    expect(find.text('Record'), findsOneWidget);

    // Check for the "Level" label.
    expect(find.text('Level'), findsOneWidget);

    // Check for the "Input Device" label.
    expect(find.text('Input Device'), findsOneWidget);

    // Check for the Record button (icon).
    expect(find.byIcon(Icons.fiber_manual_record), findsOneWidget);

    // Check for the input device dropdown.
    expect(find.byType(DropdownButton<String>), findsOneWidget);
  });
}
