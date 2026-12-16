import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'take.dart';
import 'take_processor.dart';

/// Stores each take in its own folder under `Recordings/` in the app's
/// external files directory.
/// That location needs no storage permission and is visible over USB at
/// `Android/data/PACKAGE/files/Recordings`.
class TakeRepository extends ChangeNotifier {
  TakeRepository(this.root);

  static Future<TakeRepository> open() async {
    Directory? base;
    try {
      base = await getExternalStorageDirectory();
    } catch (_) {
      // Not available on this platform.
    }
    base ??= await getApplicationDocumentsDirectory();
    final root = Directory('${base.path}/Recordings');
    await root.create(recursive: true);
    return TakeRepository(root);
  }

  final Directory root;
  List<Take> _takes = [];

  /// Newest first.
  List<Take> get takes => List.unmodifiable(_takes);

  Future<void> refresh() async {
    final found = <Take>[];
    await for (final entry in root.list()) {
      if (entry is! Directory) continue;
      final take = await _loadTake(entry);
      if (take != null) found.add(take);
    }
    found.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    _takes = found;
    notifyListeners();
  }

  Future<Take?> _loadTake(Directory dir) async {
    final meta = File('${dir.path}/take.json');
    try {
      // A take being written has no take.json yet; it is not a crashed one.
      if (_inUse.contains(_baseName(dir.path))) return null;
      if (await meta.exists()) {
        try {
          return Take.fromJson(
            dir.path,
            jsonDecode(await meta.readAsString()) as Map<String, dynamic>,
          );
        } on FormatException {
          // Damaged metadata: fall back to what the audio files say.
        } on TypeError {
          // Same, for a file that parses but lacks fields.
        }
      }
      return await _recoverTake(dir);
    } catch (e) {
      debugPrint('Skipping unreadable take ${dir.path}: $e');
      return null;
    }
  }

  /// A folder with WAV files but no take.json means the app died mid-take.
  /// The native core keeps headers fresh, so the audio is still usable.
  Future<Take?> _recoverTake(Directory dir) async {
    final wavs = [
      await for (final f in dir.list())
        if (f is File && f.path.toLowerCase().endsWith('.wav')) f,
    ]..sort((a, b) => a.path.compareTo(b.path));
    if (wavs.isEmpty) return null;
    final info = await WavInfo.read(wavs.first);
    if (info == null || info.frames == 0) return null;
    final take = Take(
      dir: dir.path,
      name: '${_baseName(dir.path)} (recovered)',
      createdAt: (await wavs.first.stat()).modified,
      sampleRate: info.sampleRate,
      bitDepth: info.bitDepth,
      channels: wavs.length > 1 ? wavs.length : info.channels,
      frames: info.frames,
      files: [for (final f in wavs) _baseName(f.path)],
    );
    await take.save();
    return take;
  }

  /// Folder / file base name for the next take, e.g. REC_0007.
  Future<String> nextBaseName() async {
    var highest = 0;
    await for (final entry in root.list()) {
      final match = RegExp(r'^REC_(\d+)$').firstMatch(_baseName(entry.path));
      if (match != null) {
        highest = highest > int.parse(match[1]!)
            ? highest
            : int.parse(match[1]!);
      }
    }
    return 'REC_${(highest + 1).toString().padLeft(4, '0')}';
  }

  String dirFor(String baseName) => '${root.path}/$baseName';

  /// Names of the folders being written right now (a running take, a
  /// render). [refresh]
  /// leaves them alone instead of "recovering" them.
  final Set<String> _inUse = {};

  /// Marks the folder of [baseName] as being written; [add] or
  /// [discardDir] ends it.
  void begin(String baseName) => _inUse.add(baseName);

  Future<void> add(Take take) async {
    _inUse.remove(_baseName(take.dir));
    await take.save();
    _takes = [take, ..._takes.where((t) => t.dir != take.dir)];
    notifyListeners();
  }

  Future<void> rename(Take take, String name) async {
    take.name = name;
    await take.save();
    notifyListeners();
  }

  Future<void> delete(Take take) async {
    final dir = Directory(take.dir);
    if (await dir.exists()) await dir.delete(recursive: true);
    _takes = _takes.where((t) => t.dir != take.dir).toList();
    notifyListeners();
  }

  /// Renders an edited copy of [source] as a new take; [source] is untouched.
  /// The heavy lifting runs in a background isolate.
  Future<Take> createProcessed(Take source, ProcessParams params) async {
    final baseName = await nextBaseName();
    final dir = dirFor(baseName);
    begin(baseName);
    await Directory(dir).create(recursive: true);
    final files = source.files.length == 1
        ? ['$baseName.wav']
        : [
            for (var i = 1; i <= source.files.length; i++)
              '${baseName}_ch$i.wav',
          ];
    try {
      final result = await _render(source.filePaths, [
        for (final f in files) '$dir/$f',
      ], params);
      final take = Take(
        dir: dir,
        name: '${source.name} (edit)',
        createdAt: DateTime.now(),
        sampleRate: source.sampleRate,
        bitDepth: source.bitDepth,
        channels: source.channels,
        frames: result.frames,
        files: files,
        peaks: result.peaks,
      );
      await add(take);
      return take;
    } catch (_) {
      await discardDir(baseName);
      rethrow;
    }
  }

  /// Renders [source] with [params] into [into] for auditioning and returns
  /// the file to play. Nothing is added to the library. A split take renders
  /// every file, so the normalisation gain matches what saving will produce,
  /// and the first channel is the one returned.
  Future<String> renderPreview(
    Take source,
    ProcessParams params,
    Directory into,
  ) async {
    await into.create(recursive: true);
    // The previous preview is out of date the moment a new one is asked
    // for; left behind, a long session on a long take would fill the disk.
    await for (final old in into.list()) {
      if (old is File && _baseName(old.path).startsWith('preview_')) {
        await old.delete().catchError((Object _) => old);
      }
    }
    // A fresh name per render: players cache by path.
    final stamp = DateTime.now().microsecondsSinceEpoch;
    final out = [
      for (var i = 0; i < source.files.length; i++)
        '${into.path}/preview_${stamp}_$i.wav',
    ];
    await _render(source.filePaths, out, params);
    return out.first;
  }

  /// Turns a WAV captured by the sample player (a scratch or tape performance on
  /// [source]) into a new take. The capture file itself is left where it is.
  Future<Take> importCapture(
    Take source,
    String wavPath, {
    String label = 'scratch',
  }) async {
    final baseName = await nextBaseName();
    final dir = dirFor(baseName);
    begin(baseName);
    await Directory(dir).create(recursive: true);
    final file = '$baseName.wav';
    try {
      final info = await WavInfo.read(File(wavPath));
      if (info == null) throw FormatException('Not a Reco WAV file: $wavPath');
      // A plain copy pass through the renderer also yields the peaks.
      final result = await _render(
        [wavPath],
        ['$dir/$file'],
        ProcessParams(startFrame: 0, endFrame: info.frames),
      );
      final take = Take(
        dir: dir,
        name: '${source.name} ($label)',
        createdAt: DateTime.now(),
        sampleRate: info.sampleRate,
        bitDepth: info.bitDepth,
        channels: info.channels,
        frames: result.frames,
        files: [file],
        peaks: result.peaks,
      );
      await add(take);
      return take;
    } catch (_) {
      await discardDir(baseName);
      rethrow;
    }
  }

  // Static so the closure sent to the isolate captures only plain data.
  static Future<ProcessResult> _render(
    List<String> src,
    List<String> dst,
    ProcessParams params,
  ) => Isolate.run(() => renderProcessed(src, dst, params));

  /// Removes a take folder that ended up with no audio (e.g. a failed start).
  Future<void> discardDir(String baseName) async {
    _inUse.remove(baseName);
    final dir = Directory(dirFor(baseName));
    if (await dir.exists()) await dir.delete(recursive: true);
  }

  static String _baseName(String path) => path.split(RegExp(r'[/\\]')).last;

  /// Prefix of the editor's working folders inside the cache.
  static const editorWorkPrefix = 'reco_edit_';

  /// Removes editor working folders a killed app left in [cache]. Call it
  /// before any editor is open.
  static Future<void> clearEditorLeftovers(Directory cache) async {
    try {
      await for (final entry in cache.list()) {
        if (entry is Directory &&
            _baseName(entry.path).startsWith(editorWorkPrefix)) {
          await entry.delete(recursive: true);
        }
      }
    } on FileSystemException {
      // Only a clean-up: the system clears the cache anyway.
    }
  }
}
