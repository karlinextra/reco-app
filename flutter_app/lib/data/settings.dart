import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../audio/audio_engine.dart';
import '../theme.dart' show AppFont;

/// User preferences, persisted with shared_preferences.
class AppSettings extends ChangeNotifier {
  AppSettings(this._prefs);

  static Future<AppSettings> load() async =>
      AppSettings(await SharedPreferences.getInstance());

  final SharedPreferences _prefs;

  static const sampleRates = [0, 44100, 48000, 96000];
  static const bitDepths = [16, 24, 32];

  /// 0 = use the device's native rate.
  int get sampleRate => _prefs.getInt('sampleRate') ?? 48000;
  set sampleRate(int v) => _set(() => _prefs.setInt('sampleRate', v));

  /// 16, 24 or 32 (float).
  int get bitDepth => _prefs.getInt('bitDepth') ?? 24;
  set bitDepth(int v) => _set(() => _prefs.setInt('bitDepth', v));

  FileMode get fileMode => FileMode.values[_prefs.getInt('fileMode') ?? 0];
  set fileMode(FileMode v) => _set(() => _prefs.setInt('fileMode', v.index));

  AppFont get font =>
      AppFont.values[(_prefs.getInt('font') ?? 0).clamp(
        0,
        AppFont.values.length - 1,
      )];
  set font(AppFont v) => _set(() => _prefs.setInt('font', v.index));

  /// Copy every finished take into the shared Music/Reco folder, where it
  /// survives uninstalling the app.
  bool get copyToMusic => _prefs.getBool('copyToMusic') ?? false;
  set copyToMusic(bool v) => _set(() => _prefs.setBool('copyToMusic', v));

  /// [InputDevice.key] of the last chosen input, empty = system default.
  String get deviceKey => _prefs.getString('deviceKey') ?? '';
  set deviceKey(String v) => _set(() => _prefs.setString('deviceKey', v));

  void _set(Future<bool> Function() write) {
    write();
    notifyListeners();
  }

  static String sampleRateLabel(int rate) => rate == 0
      ? 'Auto'
      : '${(rate / 1000).toStringAsFixed(rate % 1000 == 0 ? 0 : 1)} kHz';

  static String bitDepthLabel(int bits) =>
      bits == 32 ? '32-bit float' : '$bits-bit';
}
