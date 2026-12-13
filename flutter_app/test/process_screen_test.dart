import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show SemanticsFlag;

import 'package:flutter/material.dart';
import 'package:flutter_app/audio/fake_sample_player.dart';
import 'package:flutter_app/data/take.dart';
import 'package:flutter_app/data/take_processor.dart';
import 'package:flutter_app/data/take_repository.dart';
import 'package:flutter_app/screens/process_screen.dart';
import 'package:flutter_app/theme.dart';
import 'package:flutter_test/flutter_test.dart';

void _phone(WidgetTester tester) {
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = 2.625;
  addTearDown(tester.view.reset);
}

void main() {
  testWidgets('save is offered only once something was changed', (
    tester,
  ) async {
    _phone(tester);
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
          player: FakeSamplePlayer(),
        ),
      ),
    );

    expect(find.text('00:10.0'), findsNWidgets(2)); // End and Length
    expect(find.bySemanticsLabel('Play'), findsOneWidget);
    // The record key belongs to scratch mode only.
    expect(find.bySemanticsLabel('Record scratch'), findsNothing);
    final save = find.bySemanticsLabel('Save as new take');
    expect(tester.getSemantics(save).hasFlag(SemanticsFlag.isEnabled), isFalse);

    await tester.tap(find.text('Normalize'));
    await tester.pump();
    expect(tester.getSemantics(save).hasFlag(SemanticsFlag.isEnabled), isTrue);

    // Every tab fits the screen: nothing in the editor scrolls.
    for (final tab in ['FX', 'Scratch', 'Tape', 'Tone']) {
      // The tab row comes first; Tone has a warp mode also called Tape.
      await tester.tap(find.text(tab).first);
      await tester.pump();
      expect(find.byType(Scrollable), findsNothing);
      expect(tester.takeException(), isNull);
    }
    // The record key comes with the decks only.
    await tester.tap(find.text('Tape').first);
    await tester.pump();
    expect(find.bySemanticsLabel('Record scratch'), findsOneWidget);
    await tester.tap(find.text('FX'));
    await tester.pump();
    expect(find.bySemanticsLabel('Record scratch'), findsNothing);
    // A tab whose settings were changed says so.
    expect(find.bySemanticsLabel('Tone, changed'), findsOneWidget);
    expect(find.bySemanticsLabel('FX'), findsOneWidget);
    await tester.tap(find.text('Warm'));
    await tester.pump();
    expect(find.bySemanticsLabel('FX, changed'), findsOneWidget);

    // Dispose the screen so its polling timer does not outlive the test.
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a recorded scratch becomes a new take and opens in the editor', (
    tester,
  ) async {
    _phone(tester);
    final root = Directory.systemTemp.createTempSync('reco_scratch');
    final cache = Directory.systemTemp.createTempSync('reco_scratch_cache');
    addTearDown(() {
      root.deleteSync(recursive: true);
      cache.deleteSync(recursive: true);
    });

    // One second of a constant level, mono, 16-bit.
    const rate = 1000;
    final srcDir = Directory('${root.path}/REC_0001')..createSync();
    final pcm = ByteData(rate * 2);
    for (var i = 0; i < rate; i++) {
      pcm.setInt16(i * 2, 8000, Endian.little);
    }
    File('${srcDir.path}/REC_0001.wav').writeAsBytesSync([
      ...wavHeader(1, rate, 16, rate),
      ...pcm.buffer.asUint8List(),
    ]);
    final source = Take(
      dir: srcDir.path,
      name: 'Loop',
      createdAt: DateTime(2026),
      sampleRate: rate,
      bitDepth: 16,
      channels: 1,
      frames: rate,
      files: ['REC_0001.wav'],
      peaks: List.filled(50, 0.25),
    );
    final takes = TakeRepository(root);
    final player = FakeSamplePlayer();
    await tester.runAsync(() => takes.add(source));

    await tester.pumpWidget(
      MaterialApp(
        theme: buildRecoTheme(),
        home: ProcessScreen(
          take: source,
          takes: takes,
          player: player,
          tempRoot: cache,
        ),
      ),
    );

    // Rendering and file IO are real: tap inside runAsync, so the handlers'
    // futures complete, and let real time pass until [done].
    Future<void> tapAndWait(Finder target, bool Function() done) =>
        tester.runAsync(() async {
          await tester.tap(target);
          for (var i = 0; i < 200 && !done(); i++) {
            await Future<void>.delayed(const Duration(milliseconds: 25));
          }
        });

    // Scratch mode shows the jog and loads the audio into the player.
    await tapAndWait(find.text('Scratch'), () => player.isLoaded);
    await tester.pump();
    expect(player.isLoaded, isTrue);
    expect(player.length, rate);
    expect(find.bySemanticsLabel(RegExp('Jog wheel')), findsOneWidget);

    await tapAndWait(
      find.bySemanticsLabel('Record scratch'),
      () => player.playing,
    );
    await tester.pump();
    expect(player.playing, isTrue);
    expect(find.bySemanticsLabel('Stop recording'), findsOneWidget);

    await tapAndWait(
      find.bySemanticsLabel('Stop recording'),
      () => takes.takes.length == 2,
    );
    await tester.pumpAndSettle();

    final scratch = takes.takes.first;
    expect(scratch.name, 'Loop (scratch)');
    expect(scratch.frames, rate);
    expect(File(scratch.filePaths.single).existsSync(), isTrue);
    // The source is still there, and the editor now shows the new take.
    expect(takes.takes.last.name, 'Loop');
    expect(File(source.filePaths.single).existsSync(), isTrue);
    expect(find.text('Loop (scratch)'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
  });
}
