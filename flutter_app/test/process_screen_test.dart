import 'dart:io';
import 'dart:ui' show SemanticsFlag;

import 'package:flutter/material.dart';
import 'package:flutter_app/data/take.dart';
import 'package:flutter_app/data/take_repository.dart';
import 'package:flutter_app/screens/process_screen.dart';
import 'package:flutter_app/theme.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('save is offered only once something was changed', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.625;
    addTearDown(tester.view.reset);

    final take = Take(
      dir: 'unused',
      name: 'Interview',
      createdAt: DateTime(2026),
      sampleRate: 48000,
      bitDepth: 24,
      channels: 2,
      frames: 48000 * 10,
      files: ['a.wav'],
      peaks: List.filled(100, 0.5),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: buildRecoTheme(),
        home: ProcessScreen(
          take: take,
          takes: TakeRepository(Directory.systemTemp),
        ),
      ),
    );

    expect(find.text('00:10.0'), findsNWidgets(2)); // END and LENGTH
    final save = find.bySemanticsLabel('SAVE AS NEW TAKE');
    expect(tester.getSemantics(save).hasFlag(SemanticsFlag.isEnabled), isFalse);

    await tester.tap(find.text('NORMALIZE'));
    await tester.pump();
    expect(tester.getSemantics(save).hasFlag(SemanticsFlag.isEnabled), isTrue);
  });
}
