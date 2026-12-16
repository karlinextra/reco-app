import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

/// One recording: a folder with one or more WAV files and a `take.json`.
class Take {
  Take({
    required this.dir,
    required this.name,
    required this.createdAt,
    required this.sampleRate,
    required this.bitDepth,
    required this.channels,
    required this.frames,
    required this.files,
    this.peaks = const [],
    this.droppedFrames = 0,
    this.interruptions = const [],
  });

  /// Absolute path of the take folder.
  final String dir;

  /// Display name; renaming a take changes only this, never the files.
  String name;
  final DateTime createdAt;
  final int sampleRate;
  final int bitDepth;
  final int channels;
  final int frames;

  /// WAV file names inside [dir], in channel order.
  final List<String> files;

  /// Waveform overview: linear peaks 0..1 spread evenly over the take.
  final List<double> peaks;
  final int droppedFrames;

  /// Stretches, as (start, end) frames of the take, while a call or another
  /// app had the microphone: Android fed the take silence there.
  final List<(int, int)> interruptions;

  Duration get duration => sampleRate > 0
      ? Duration(microseconds: frames * 1000000 ~/ sampleRate)
      : Duration.zero;

  List<String> get filePaths => [for (final f in files) '$dir/$f'];

  String get formatLabel =>
      '${(sampleRate / 1000).toStringAsFixed(sampleRate % 1000 == 0 ? 0 : 1)} kHz · '
      '${bitDepth == 32 ? '32f' : '$bitDepth-bit'} · $channels ch';

  Map<String, dynamic> toJson() => {
    'name': name,
    'createdAt': createdAt.toIso8601String(),
    'sampleRate': sampleRate,
    'bitDepth': bitDepth,
    'channels': channels,
    'frames': frames,
    'files': files,
    'peaks': [for (final p in peaks) double.parse(p.toStringAsFixed(3))],
    'droppedFrames': droppedFrames,
    if (interruptions.isNotEmpty)
      'interruptions': [
        for (final (start, end) in interruptions) [start, end],
      ],
  };

  /// Written beside the real file and renamed over it, so a full disk or a
  /// killed app never leaves a truncated take.json.
  Future<void> save() async {
    final temp = File('$dir/take.json.tmp');
    await temp.writeAsString(jsonEncode(toJson()), flush: true);
    await temp.rename('$dir/take.json');
  }

  static Take fromJson(String dir, Map<String, dynamic> j) => Take(
    dir: dir,
    name: j['name'] as String,
    createdAt: DateTime.parse(j['createdAt'] as String),
    sampleRate: j['sampleRate'] as int,
    bitDepth: j['bitDepth'] as int,
    channels: j['channels'] as int,
    frames: j['frames'] as int,
    files: (j['files'] as List).cast<String>(),
    peaks: [
      for (final p in (j['peaks'] as List? ?? const [])) (p as num).toDouble(),
    ],
    droppedFrames: (j['droppedFrames'] as int?) ?? 0,
    interruptions: [
      for (final r in (j['interruptions'] as List? ?? const []))
        ((r as List)[0] as int, r[1] as int),
    ],
  );
}

/// Format fields of a WAV file written by the native core (104-byte
/// WAVE_FORMAT_EXTENSIBLE header, see native_audio/src/wav_writer.cpp).
class WavInfo {
  const WavInfo(
    this.channels,
    this.sampleRate,
    this.bitDepth,
    this.frames, {
    this.dataOffset = headerSize,
  });
  final int channels;
  final int sampleRate;
  final int bitDepth;
  final int frames;

  /// Byte offset of the first sample.
  final int dataOffset;

  /// Size of the header the app writes (native WavWriter and [wavHeader]):
  /// RIFF, a JUNK chunk that becomes ds64 past 4 GB (RF64), fmt, data.
  /// Takes recorded before RF64 support have a 68-byte header; [parse]
  /// reads both.
  static const headerSize = 104;

  /// Enough of the file start to reach the data chunk of either layout.
  static const _probeBytes = 512;

  /// Returns null when [file] is not one of our WAV files.
  static Future<WavInfo?> read(File file) async {
    final raf = await file.open();
    try {
      final bytes = await raf.read(_probeBytes);
      return parse(bytes, await raf.length());
    } finally {
      await raf.close();
    }
  }

  /// Reads the format from the first bytes of a WAV ([head]) of
  /// [fileLength] bytes; null when it is not a WAV this app can read.
  static WavInfo? parse(Uint8List head, int fileLength) {
    if (head.length < 12) return null;
    final riff = String.fromCharCodes(head, 0, 4);
    if ((riff != 'RIFF' && riff != 'RF64') ||
        String.fromCharCodes(head, 8, 12) != 'WAVE') {
      return null;
    }
    final data = ByteData.sublistView(head);
    int? channels, sampleRate, blockAlign, bits;
    var pos = 12;
    while (pos + 8 <= head.length) {
      final id = String.fromCharCodes(head, pos, pos + 4);
      final size = data.getUint32(pos + 4, Endian.little);
      if (id == 'fmt ' && pos + 24 <= head.length) {
        channels = data.getUint16(pos + 10, Endian.little);
        sampleRate = data.getUint32(pos + 12, Endian.little);
        blockAlign = data.getUint16(pos + 20, Endian.little);
        bits = data.getUint16(pos + 22, Endian.little);
      } else if (id == 'data') {
        if (channels == null || channels == 0 || blockAlign == 0) return null;
        final offset = pos + 8;
        // Trust the file length over the header: the header may be up to two
        // seconds stale if the app was killed mid-take, and reads 0xFFFFFFFF
        // in an RF64 file.
        return WavInfo(
          channels,
          sampleRate!,
          bits!,
          math.max(0, fileLength - offset) ~/ blockAlign!,
          dataOffset: offset,
        );
      }
      pos += 8 + size + (size & 1);
    }
    return null;
  }
}
