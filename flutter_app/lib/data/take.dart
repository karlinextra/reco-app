import 'dart:convert';
import 'dart:io';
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
  };

  Future<void> save() =>
      File('$dir/take.json').writeAsString(jsonEncode(toJson()));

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
  );
}

/// Format fields of a WAV file written by the native core (68-byte
/// WAVE_FORMAT_EXTENSIBLE header, see native_audio/src/wav_writer.cpp).
class WavInfo {
  const WavInfo(this.channels, this.sampleRate, this.bitDepth, this.frames);
  final int channels;
  final int sampleRate;
  final int bitDepth;
  final int frames;

  static const headerSize = 68;

  /// Returns null when [file] is not one of our WAV files.
  static Future<WavInfo?> read(File file) async {
    final raf = await file.open();
    try {
      final bytes = await raf.read(headerSize);
      if (bytes.length < headerSize) return null;
      final data = ByteData.sublistView(bytes);
      if (String.fromCharCodes(bytes, 0, 4) != 'RIFF' ||
          String.fromCharCodes(bytes, 8, 12) != 'WAVE') {
        return null;
      }
      final channels = data.getUint16(22, Endian.little);
      final sampleRate = data.getUint32(24, Endian.little);
      final blockAlign = data.getUint16(32, Endian.little);
      final bits = data.getUint16(34, Endian.little);
      if (channels == 0 || blockAlign == 0) return null;
      // Trust the file length over the header: the header may be up to two
      // seconds stale if the app was killed mid-take.
      final dataBytes = await raf.length() - headerSize;
      return WavInfo(channels, sampleRate, bits, dataBytes ~/ blockAlign);
    } finally {
      await raf.close();
    }
  }
}
