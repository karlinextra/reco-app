import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../audio/audio_engine.dart';
import '../audio/platform_bridge.dart';
import '../data/settings.dart';
import '../data/take.dart';
import '../data/take_repository.dart';

enum RecorderStatus {
  starting,
  needsPermission,
  permissionBlocked,
  error,
  ready,
}

enum PermissionOutcome { granted, denied, blocked }

/// Who, if anyone, has taken the microphone away from Reco.
enum InputTaken {
  none,

  /// A phone or VoIP call.
  call,

  /// Another app (Android 10+ gives the mic to the newest or privileged one).
  otherApp,
}

/// UI-side state of one mixer strip. The engine holds the same values.
class ChannelStrip {
  ChannelStrip({required this.source, required this.channel, this.pan = 0});

  /// Slot of the source this strip listens to; [noSource] when its device
  /// went away.
  int source;

  /// Channel of that source, from 0.
  int channel;
  double gainDb = 0;

  /// -1 = left, 0 = centre, 1 = right.
  double pan;
  bool mute = false;
  bool solo = false;

  /// Linked with the next strip: their faders, mute and solo move together.
  bool linkNext = false;

  static const noSource = -1;
}

/// One entry of a strip's input menu: a channel of a connected device.
class StripInputChoice {
  const StripInputChoice(this.device, this.channel);
  final InputDevice device;
  final int channel;
}

/// Meter values refreshed ~30 times a second. Kept apart from
/// [RecorderController] so only the meter widgets repaint at that rate.
class Meters extends ChangeNotifier {
  static const minDb = -60.0;

  /// Rolling window of master peaks for the live waveform (linear 0..1).
  static const waveformPoints = 240;

  List<double> levelDb = [];
  List<double> holdDb = [];
  List<bool> clip = [];
  double masterDb = minDb;

  /// Left and right of the master.
  final List<double> waveformLeft = List.filled(
    waveformPoints,
    0,
    growable: true,
  );
  final List<double> waveformRight = List.filled(
    waveformPoints,
    0,
    growable: true,
  );

  void _resize(int strips) {
    levelDb = List.filled(strips, minDb);
    holdDb = List.filled(strips, minDb);
    clip = List.filled(strips, false);
  }

  void _notify() => notifyListeners();
}

/// Owns the audio engine: devices, the mixer strips, metering and the
/// record / pause / stop transport.
class RecorderController extends ChangeNotifier with WidgetsBindingObserver {
  RecorderController({
    required this.engine,
    required this.bridge,
    required this.settings,
    required this.takes,
    required this.requestPermission,
    this.requestStoragePermission,
  });

  final AudioEngine engine;
  final PlatformBridge bridge;
  final AppSettings settings;
  final TakeRepository takes;
  final Future<PermissionOutcome> Function() requestPermission;

  /// Asks for storage access to save to Music on Android 9 and older; true
  /// when granted. Null: nothing to ask.
  final Future<bool> Function()? requestStoragePermission;

  /// Folder under Music where takes are saved.
  static const musicFolder = 'Music/Reco';

  static const _tick = Duration(milliseconds: 33);
  static const _meterFallDbPerTick = 0.9; // ~27 dB/s
  static const _holdTicks = 45; // 1.5 s
  static const _clipTicks = 60; // 2 s
  static const _savedPeakBuckets = 300;

  /// A take stops while this much is still free, so the last header refresh,
  /// take.json and the system itself still find room.
  static const storageReserveBytes = 64 * 1024 * 1024;

  /// A take does not start with less than this free (two reserves).
  static const _minFreeToStartBytes = 2 * storageReserveBytes;

  /// Free space is read about once a second, not at meter rate.
  static const _freeSpaceTicks = 30;

  /// Below this much recording time left the record screen warns.
  static const lowStorageTime = Duration(minutes: 10);

  /// More strips than this do not fit a phone screen side by side.
  static const maxStrips = 8;
  static const minGainDb = -24.0;
  static const maxGainDb = 24.0;

  final meters = Meters();
  final elapsed = ValueNotifier<Duration>(Duration.zero);

  /// Recording time the free storage still holds at the current format;
  /// null when the free space is unknown.
  final freeTime = ValueNotifier<Duration?>(null);

  /// Audio of the current take that never reached it: dropouts, and the time
  /// the input was gone while it was reopened.
  final lostTime = ValueNotifier<Duration>(Duration.zero);

  /// Whether a call or another app has the microphone (read about once a
  /// second). Android keeps the stream running and feeds it silence.
  final inputTaken = ValueNotifier<InputTaken>(InputTaken.none);

  /// One-off messages for the user (a take stopped because the disk is full,
  /// ...). The app shell shows each one and sets it back to null.
  final notice = ValueNotifier<String?>(null);

  RecorderStatus status = RecorderStatus.starting;
  String errorMessage = '';
  List<InputDevice> devices = [InputDevice.systemDefault];

  /// The main input: source 0, the clock everything else follows.
  InputDevice device = InputDevice.systemDefault;
  List<ChannelStrip> strips = [];

  /// Device per source slot; slot 0 mirrors [device].
  final List<InputDevice?> _sources = List.filled(AudioEngine.maxSources, null);

  /// What the current [strips] were laid out for; a different main input or
  /// channel count gets a fresh default layout.
  String? _layoutKey;

  /// Name the next take will get; the user may edit it before recording.
  String takeName = '';
  bool _takeNameEdited = false;

  Timer? _timer;
  List<int> _holdAge = [];
  List<int> _clipAge = [];
  final List<double> _takePeaks = [];
  String? _takeBaseName;
  DateTime? _takeStarted;
  FileMode _takeFileMode = FileMode.mix;
  int _takeTracks = 0;
  bool _busy = false;

  /// A take was started here and not filed yet. Unlike [isTakeActive] it
  /// stays true when the core is stopped from outside (the notification).
  bool _takeOpen = false;

  /// The app is hidden: with no take running the microphone stays closed.
  bool _inBackground = false;
  int _freeSpaceAge = _freeSpaceTicks;

  /// A storage stop is under way; keeps the poll from starting another.
  bool _stoppingForStorage = false;

  /// Finished interruptions of the current take, in frames.
  final List<(int, int)> _interruptions = [];

  /// Frame where the running interruption began; null when there is none.
  int? _interruptedAt;
  bool _inputCheckBusy = false;

  EngineState get state => engine.state;
  bool get isRecording => state == EngineState.recording;
  bool get isPaused => state == EngineState.paused;
  bool get isTakeActive => isRecording || isPaused;
  int get sampleRate => engine.sampleRate;
  int get droppedFrames => engine.droppedFrames;

  /// Strips cannot be added or removed during a take: with separate tracks
  /// the files are already laid out.
  bool get canAddStrip => !isTakeActive && strips.length < maxStrips;
  bool get canRemoveStrip => !isTakeActive && strips.length > 1;

  Future<void> init() async {
    WidgetsBinding.instance.addObserver(this);
    bridge.onDevicesChanged = _onDevicesChanged;
    settings.addListener(_onSettingsChanged);
    // The core lives as long as the process, and the recording notification
    // keeps the process alive after the UI is swiped away. A take still
    // running from then has no owner any more: finish its files here, and
    // the refresh below files it from them.
    final orphan =
        engine.state == EngineState.recording ||
        engine.state == EngineState.paused;
    if (orphan) {
      engine.stopRecording();
      await bridge.stopRecordingService();
    }
    await takes.refresh();
    if (orphan) {
      notice.value =
          'A take was still running in the background. It was stopped and saved.';
    }
    await _prepareNextTakeName();
    await start();
  }

  /// Asks for the microphone permission and opens the input stream.
  Future<void> start() async {
    final outcome = await requestPermission();
    if (outcome != PermissionOutcome.granted) {
      status = outcome == PermissionOutcome.blocked
          ? RecorderStatus.permissionBlocked
          : RecorderStatus.needsPermission;
      notifyListeners();
      return;
    }
    await refreshDevices();
    _openSources();
  }

  Future<void> refreshDevices() async {
    devices = await bridge.listInputDevices();
    final wanted = settings.deviceKey;
    device = devices.firstWhere(
      (d) => d.key == wanted,
      orElse: () => InputDevice.systemDefault,
    );
    notifyListeners();
  }

  /// Chooses the main input. The strips are laid out afresh for it.
  Future<void> selectDevice(InputDevice selected) async {
    if (isTakeActive) return;
    device = selected;
    settings.deviceKey = selected.id == 0 ? '' : selected.key;
    _layoutKey = null;
    _openSources();
  }

  /// Opens the main input, then every extra device the strips still use.
  void _openSources() {
    // Opening the main input ends a running take in the core, and a hidden
    // app must not hold the microphone: both wait for a better moment.
    if (isTakeActive || _inBackground) return;
    var ok = engine.openSource(
      slot: 0,
      deviceId: device.id,
      sampleRate: settings.sampleRate,
      channelCount: device.preferredChannels,
    );
    if (!ok && device.id != 0) {
      // The remembered device is gone or refuses the format: use the default.
      device = InputDevice.systemDefault;
      ok = engine.openSource(
        slot: 0,
        deviceId: 0,
        sampleRate: settings.sampleRate,
        channelCount: 2,
      );
    }
    if (!ok) {
      status = RecorderStatus.error;
      errorMessage = engine.lastError;
      _timer?.cancel();
      notifyListeners();
      return;
    }
    _sources[0] = device;

    final masterChannels = engine.sourceChannels(0);
    final layoutKey = '${device.key}#$masterChannels';
    if (_layoutKey != layoutKey) {
      _layoutKey = layoutKey;
      _sources.fillRange(1, _sources.length, null);
      final count = math.min(masterChannels, maxStrips);
      strips = [
        for (var i = 0; i < count; i++)
          // A lone channel sits in the middle; otherwise odd channels go
          // left and even ones right, which is how stereo pairs arrive.
          ChannelStrip(
            source: 0,
            channel: i,
            pan: count == 1 ? 0 : (i.isEven ? -1 : 1),
          ),
      ];
    } else {
      _reopenExtraSources();
    }
    _pushStrips();

    _lastRate = settings.sampleRate;
    status = RecorderStatus.ready;
    _timer?.cancel();
    _timer = Timer.periodic(_tick, (_) => _poll());
    notifyListeners();
  }

  /// After the main input was reopened (the app came back, the rate changed):
  /// bring back the extra devices, found again by their key because ids
  /// change when a device is re-plugged.
  void _reopenExtraSources() {
    for (var slot = 1; slot < _sources.length; slot++) {
      final wanted = _sources[slot];
      if (wanted == null) continue;
      final found = devices.where((d) => d.key == wanted.key).firstOrNull;
      final ok =
          found != null &&
          engine.openSource(
            slot: slot,
            deviceId: found.id,
            sampleRate: 0,
            channelCount: found.preferredChannels,
          );
      if (ok) {
        _sources[slot] = found;
      } else {
        _dropSource(slot);
      }
    }
  }

  /// Forgets an extra device; strips that listened to it go silent.
  void _dropSource(int slot) {
    engine.closeSource(slot);
    _sources[slot] = null;
    for (final strip in strips) {
      if (strip.source == slot) strip.source = ChannelStrip.noSource;
    }
    // The core must forget the slot too, or the strip would pick up whatever
    // device is opened in it next.
    for (var i = 0; i < strips.length; i++) {
      if (strips[i].source == ChannelStrip.noSource) {
        engine.setStripInput(
          i,
          source: ChannelStrip.noSource,
          channel: strips[i].channel,
        );
      }
    }
  }

  /// Sends the whole mixer state to the engine and sizes the meters.
  void _pushStrips() {
    engine.setStripCount(strips.length);
    for (var i = 0; i < strips.length; i++) {
      final strip = strips[i];
      engine.setStripInput(i, source: strip.source, channel: strip.channel);
      engine.setGainDb(i, strip.gainDb);
      engine.setPan(i, strip.pan);
      engine.setMute(i, strip.mute);
      engine.setSolo(i, strip.solo);
    }
    if (meters.levelDb.length != strips.length) {
      meters._resize(strips.length);
      _holdAge = List.filled(strips.length, 0);
      _clipAge = List.filled(strips.length, 0);
    }
  }

  // --- Strips ---------------------------------------------------------------

  /// Short name of a strip's input, for the strip header.
  String stripLabel(int index) {
    final strip = strips[index];
    final source = strip.source < 0 ? null : _sources[strip.source];
    if (source == null) return 'No input';
    final prefix = switch (source.kind) {
      'builtin' => 'Mic',
      'usb' => 'USB',
      'wired' => 'Line',
      'bluetooth' => 'BT',
      _ => 'In',
    };
    return '$prefix ${strip.channel + 1}';
  }

  /// The device a strip listens to, null when it has none.
  InputDevice? stripDevice(int index) {
    final slot = strips[index].source;
    return slot < 0 ? null : _sources[slot];
  }

  /// Everything a strip can listen to: each channel of the main input and of
  /// every other connected device.
  List<StripInputChoice> get inputChoices {
    final result = <StripInputChoice>[];
    final others = devices.where((d) => d.id != 0 && d.id != device.id);
    for (final d in [device, ...others]) {
      final slot = _slotOf(d);
      final channels = slot == null
          ? d.preferredChannels
          : engine.sourceChannels(slot);
      for (var ch = 0; ch < channels; ch++) {
        result.add(StripInputChoice(d, ch));
      }
    }
    return result;
  }

  int? _slotOf(InputDevice d) {
    for (var slot = 0; slot < _sources.length; slot++) {
      if (_sources[slot]?.id == d.id) return slot;
    }
    return null;
  }

  /// Points a strip at a channel of a device, opening the device if it is
  /// not in use yet. Returns false (see [errorMessage]) when it cannot.
  bool setStripInput(int index, InputDevice input, int channel) {
    var slot = _slotOf(input);
    if (slot == null) {
      slot = _sources.indexOf(null, 1);
      if (slot < 0) {
        errorMessage =
            'No more than ${AudioEngine.maxSources} devices can be used at once.';
        notifyListeners();
        return false;
      }
      final ok = engine.openSource(
        slot: slot,
        deviceId: input.id,
        sampleRate: 0,
        channelCount: input.preferredChannels,
      );
      if (!ok) {
        errorMessage = engine.lastError;
        notifyListeners();
        return false;
      }
      _sources[slot] = input;
    }
    final available = engine.sourceChannels(slot);
    strips[index]
      ..source = slot
      ..channel = available == 0 ? 0 : channel.clamp(0, available - 1);
    engine.setStripInput(index, source: slot, channel: strips[index].channel);
    _closeUnusedSources();
    notifyListeners();
    return true;
  }

  void _closeUnusedSources() {
    for (var slot = 1; slot < _sources.length; slot++) {
      if (_sources[slot] != null && !strips.any((s) => s.source == slot)) {
        engine.closeSource(slot);
        _sources[slot] = null;
      }
    }
  }

  /// Adds a strip on the first input channel no strip listens to yet.
  void addStrip() {
    if (!canAddStrip) return;
    var source = 0, channel = 0;
    search:
    for (var slot = 0; slot < _sources.length; slot++) {
      if (_sources[slot] == null) continue;
      for (var ch = 0; ch < engine.sourceChannels(slot); ch++) {
        if (!strips.any((s) => s.source == slot && s.channel == ch)) {
          source = slot;
          channel = ch;
          break search;
        }
      }
    }
    strips.add(ChannelStrip(source: source, channel: channel));
    _pushStrips();
    notifyListeners();
  }

  void removeStrip(int index) {
    if (!canRemoveStrip) return;
    final linkedOn = strips[index].linkNext;
    strips.removeAt(index);
    // A link does not jump over the gap: the strip before keeps its link
    // only if the removed one was itself linked onward.
    if (index > 0 && !linkedOn) strips[index - 1].linkNext = false;
    strips.last.linkNext = false;
    _closeUnusedSources();
    _pushStrips();
    notifyListeners();
  }

  /// Indices of the strips linked with [index], itself included.
  List<int> linkGroup(int index) {
    var first = index, last = index;
    while (first > 0 && strips[first - 1].linkNext) {
      first--;
    }
    while (last < strips.length - 1 && strips[last].linkNext) {
      last++;
    }
    return [for (var i = first; i <= last; i++) i];
  }

  /// Links or unlinks a strip with the one to its right.
  void toggleLink(int index) {
    if (index < 0 || index >= strips.length - 1) return;
    strips[index].linkNext = !strips[index].linkNext;
    notifyListeners();
  }

  /// Moves a fader. Linked strips move by the same number of dB and keep
  /// their offsets: the move stops when the first of them reaches an end.
  void setGainDb(int index, double gainDb) {
    final group = linkGroup(index);
    var delta = gainDb.clamp(minGainDb, maxGainDb) - strips[index].gainDb;
    for (final i in group) {
      delta = delta.clamp(
        minGainDb - strips[i].gainDb,
        maxGainDb - strips[i].gainDb,
      );
    }
    for (final i in group) {
      strips[i].gainDb += delta;
      engine.setGainDb(i, strips[i].gainDb);
    }
    notifyListeners();
  }

  void setPan(int index, double pan) {
    strips[index].pan = pan.clamp(-1.0, 1.0);
    engine.setPan(index, strips[index].pan);
    notifyListeners();
  }

  void toggleMute(int index) {
    final muted = !strips[index].mute;
    for (final i in linkGroup(index)) {
      strips[i].mute = muted;
      engine.setMute(i, muted);
    }
    notifyListeners();
  }

  void toggleSolo(int index) {
    final solo = !strips[index].solo;
    for (final i in linkGroup(index)) {
      strips[i].solo = solo;
      engine.setSolo(i, solo);
    }
    notifyListeners();
  }

  // --- Takes ----------------------------------------------------------------

  void renameNextTake(String name) {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return;
    takeName = trimmed;
    _takeNameEdited = true;
    notifyListeners();
  }

  Future<void> _prepareNextTakeName() async {
    _takeBaseName = await takes.nextBaseName();
    takeName = _takeBaseName!;
    _takeNameEdited = false;
    notifyListeners();
  }

  Future<void> startRecording() async {
    if (_busy || status != RecorderStatus.ready || state != EngineState.ready) {
      return;
    }
    final free = engine.freeBytes(takes.root.path);
    if (free != null && free < _minFreeToStartBytes) {
      notice.value = 'Not enough free storage to record.';
      return;
    }
    _busy = true;
    try {
      final baseName = await takes.nextBaseName();
      if (!_takeNameEdited) takeName = baseName;
      _takeBaseName = baseName;
      takes.begin(baseName);
      await Directory(takes.dirFor(baseName)).create(recursive: true);
      _takeFileMode = settings.fileMode;
      _takeTracks = strips.length;
      final ok = engine.startRecording(
        dir: takes.dirFor(baseName),
        baseName: baseName,
        bitDepth: settings.bitDepth,
        fileMode: _takeFileMode,
      );
      if (!ok) {
        await takes.discardDir(baseName);
        errorMessage = engine.lastError;
        notice.value = 'Cannot start recording: $errorMessage';
        notifyListeners();
        return;
      }
      _takeOpen = true;
      _takeStarted = DateTime.now();
      _takePeaks.clear();
      _interruptions.clear();
      _interruptedAt = inputTaken.value == InputTaken.none ? null : 0;
      lostTime.value = Duration.zero;
      elapsed.value = Duration.zero;
      await bridge.startRecordingService(takeName);
      notifyListeners();
    } finally {
      _busy = false;
    }
  }

  void togglePause() {
    if (isRecording) {
      engine.pauseRecording();
    } else if (isPaused) {
      engine.resumeRecording();
    }
    notifyListeners();
  }

  /// Stops the take, finalises the files and adds it to the library.
  Future<Take?> stopRecording() async {
    if (_busy || !(isTakeActive || _takeOpen)) return null;
    _busy = true;
    try {
      final rate = engine.sampleRate;
      final tracks = _takeFileMode == FileMode.tracks;
      engine.stopRecording();
      await bridge.stopRecordingService();

      final baseName = _takeBaseName!;
      // What the files hold: less than was recorded if the disk failed.
      final frames = engine.writtenFrames;
      _takeOpen = false;
      if (_interruptedAt != null) {
        _interruptions.add((_interruptedAt!, frames));
        _interruptedAt = null;
      }
      // Nothing can be interrupted past the end of the files (a disk error
      // cuts them short), and an empty stretch is not worth keeping.
      final interruptions = [
        for (final (from, to) in _interruptions)
          if (math.min(from, frames) < math.min(to, frames))
            (math.min(from, frames), math.min(to, frames)),
      ];
      Take? take;
      if (frames == 0) {
        await takes.discardDir(baseName);
      } else {
        take = Take(
          dir: takes.dirFor(baseName),
          name: takeName,
          createdAt: _takeStarted ?? DateTime.now(),
          sampleRate: rate,
          bitDepth: settings.bitDepth,
          // The mix is always stereo; tracks are one mono file per strip.
          channels: tracks ? _takeTracks : 2,
          frames: frames,
          files: tracks
              ? [for (var i = 1; i <= _takeTracks; i++) '${baseName}_ch$i.wav']
              : ['$baseName.wav'],
          peaks: _downsample(_takePeaks, _savedPeakBuckets),
          droppedFrames: engine.droppedFrames,
          interruptions: interruptions,
        );
        try {
          await takes.add(take);
          if (settings.copyToMusic) unawaited(_autoCopy(take));
        } on FileSystemException {
          // The audio is on disk; without take.json the library recovers
          // the take from its files the next time it is read.
          notice.value =
              'The take was recorded, but its details could not be saved.';
          take = null;
        }
      }
      if (engine.writeError != WriteError.none && !_stoppingForStorage) {
        notice.value = _writeErrorText(engine.writeError, take);
      }
      await _prepareNextTakeName();
      return take;
    } finally {
      _busy = false;
    }
  }

  static List<double> _downsample(List<double> peaks, int buckets) {
    if (peaks.length <= buckets) return List.of(peaks);
    return [
      for (var b = 0; b < buckets; b++)
        peaks
            .sublist(
              b * peaks.length ~/ buckets,
              math.max(
                (b + 1) * peaks.length ~/ buckets,
                b * peaks.length ~/ buckets + 1,
              ),
            )
            .reduce(math.max),
    ];
  }

  void _poll() {
    // Stopped from the notification: the core has closed the files, the
    // take still has to be filed.
    if (_takeOpen && !isTakeActive && !_busy) unawaited(stopRecording());
    final lost = engine.lostSources;
    if (lost & 1 != 0) {
      _recoverFromLostStream();
      return;
    }
    if (lost != 0) {
      // An extra device was unplugged: the take goes on without it.
      for (var slot = 1; slot < AudioEngine.maxSources; slot++) {
        if (lost & (1 << slot) != 0) _dropSource(slot);
      }
      notifyListeners();
    }

    final frame = engine.readLevels();
    final n = math.min(frame.peaks.length, meters.levelDb.length);
    for (var i = 0; i < n; i++) {
      final db = _toDb(frame.peaks[i]);
      meters.levelDb[i] = math.max(db, meters.levelDb[i] - _meterFallDbPerTick);
      if (db >= meters.holdDb[i] || ++_holdAge[i] > _holdTicks) {
        meters.holdDb[i] = db;
        _holdAge[i] = 0;
      }
      if (frame.clips[i]) {
        meters.clip[i] = true;
        _clipAge[i] = 0;
      } else if (meters.clip[i] && ++_clipAge[i] > _clipTicks) {
        meters.clip[i] = false;
      }
    }
    final left = frame.masterPeaks[0].clamp(0.0, 1.0);
    final right = frame.masterPeaks[1].clamp(0.0, 1.0);
    final master = math.max(left, right);
    meters.masterDb = math.max(
      _toDb(master),
      meters.masterDb - _meterFallDbPerTick,
    );
    if (!isPaused) {
      meters.waveformLeft
        ..removeAt(0)
        ..add(left);
      meters.waveformRight
        ..removeAt(0)
        ..add(right);
    }
    if (isRecording) {
      _takePeaks.add(master);
    }
    _checkStorage();
    if (isTakeActive && sampleRate > 0) {
      final lost = engine.droppedFrames;
      if (lost * 10 ~/ sampleRate != lostTime.value.inMilliseconds ~/ 100) {
        lostTime.value = Duration(microseconds: lost * 1000000 ~/ sampleRate);
      }
    }
    if (isTakeActive && sampleRate > 0) {
      final now = Duration(
        milliseconds: engine.recordedFrames * 1000 ~/ sampleRate,
      );
      if (now.inMilliseconds ~/ 100 != elapsed.value.inMilliseconds ~/ 100) {
        elapsed.value = now;
      }
    }
    meters._notify();
  }

  /// Bytes a second of the take (or of the next one) needs on disk.
  int get _bytesPerSecond {
    final tracks = isTakeActive
        ? _takeFileMode == FileMode.tracks
        : settings.fileMode == FileMode.tracks;
    final channels = tracks ? (isTakeActive ? _takeTracks : strips.length) : 2;
    return sampleRate * math.max(channels, 1) * settings.bitDepth ~/ 8;
  }

  /// Stops the take when the disk fails or is about to be full, and keeps
  /// [freeTime] current.
  void _checkStorage() {
    if (isTakeActive &&
        !_stoppingForStorage &&
        engine.writeError != WriteError.none) {
      _stopForStorage(_writeErrorText(engine.writeError, null));
      return;
    }
    if (++_freeSpaceAge < _freeSpaceTicks) return;
    _freeSpaceAge = 0;
    unawaited(_checkInput());
    final free = engine.freeBytes(takes.root.path);
    final rate = _bytesPerSecond;
    freeTime.value = free == null || rate <= 0
        ? null
        : Duration(seconds: math.max(0, free - storageReserveBytes) ~/ rate);
    if (isTakeActive &&
        !_stoppingForStorage &&
        free != null &&
        free < storageReserveBytes) {
      _stopForStorage('Storage is almost full: the take was stopped.');
    }
  }

  Future<void> _stopForStorage(String message) async {
    _stoppingForStorage = true;
    try {
      final take = await stopRecording();
      notice.value = take == null ? message : '$message Saved ${take.name}.';
    } finally {
      _stoppingForStorage = false;
      // Read the free space again on the next tick.
      _freeSpaceAge = _freeSpaceTicks;
    }
  }

  static String _writeErrorText(WriteError error, Take? saved) {
    final what = error == WriteError.diskFull
        ? 'Storage is full: the take was stopped.'
        : 'Cannot write to storage: the take was stopped.';
    return saved == null ? what : '$what Saved ${saved.name}.';
  }

  static double _toDb(double linear) => linear <= 0.001
      ? Meters.minDb
      : math.max(Meters.minDb, 20 * math.log(linear) / math.ln10);

  /// The main input was unplugged: keep what was recorded and fall back to
  /// another input.
  /// The main input's stream died. During a take it is reopened on the same
  /// device and the take goes on (the gap counts as lost time); only when the
  /// device is gone, or will not reopen, is the take stopped and saved.
  Future<void> _recoverFromLostStream() async {
    _timer?.cancel();
    if (isTakeActive) {
      final wanted = device;
      await refreshDevices();
      final present = wanted.id == 0 || devices.any((d) => d.id == wanted.id);
      if (present &&
          engine.reopenMaster(
            deviceId: wanted.id,
            channelCount: wanted.preferredChannels,
          )) {
        _timer = Timer.periodic(_tick, (_) => _poll());
        return;
      }
      final take = await stopRecording();
      if (isTakeActive) {
        // Something else is busy with the take; look again on the next poll.
        _timer = Timer.periodic(_tick, (_) => _poll());
        return;
      }
      notice.value = take == null
          ? 'The input was lost: the take was stopped.'
          : 'The input was lost: the take was stopped. Saved ${take.name}.';
    }
    await refreshDevices();
    _openSources();
  }

  /// Asks Android who has the microphone and keeps [inputTaken] and the
  /// take's interruptions up to date.
  Future<void> _checkInput() async {
    if (_inputCheckBusy) return;
    _inputCheckBusy = true;
    try {
      final status = await bridge.inputStatus(
        sessions: [
          for (var slot = 0; slot < AudioEngine.maxSources; slot++)
            if (engine.sourceSession(slot) >= 0) engine.sourceSession(slot),
        ],
      );
      final taken = status == null
          ? InputTaken.none
          : status.inCall
          ? InputTaken.call
          : status.silenced
          ? InputTaken.otherApp
          : InputTaken.none;
      if (taken == inputTaken.value) return;
      inputTaken.value = taken;
      if (!isTakeActive) return;
      final frame = engine.recordedFrames;
      if (taken != InputTaken.none) {
        _interruptedAt ??= frame;
      } else if (_interruptedAt != null) {
        _interruptions.add((_interruptedAt!, frame));
        _interruptedAt = null;
      }
    } finally {
      _inputCheckBusy = false;
    }
  }

  /// Copies [take] into Music/Reco; returns what to tell the user.
  Future<String> saveToMusic(Take take) async {
    final safe = take.name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_').trim();
    final base = safe.isEmpty ? 'Take' : safe;
    final many = take.files.length > 1;
    final names = [
      for (var i = 0; i < take.files.length; i++)
        many ? '${base}_ch${i + 1}.wav' : '$base.wav',
    ];
    Future<void> copy() => bridge.exportToMusic(
      files: take.filePaths,
      names: names,
      folder: many ? base : null,
    );
    try {
      try {
        await copy();
      } on ExportException catch (e) {
        final ask = requestStoragePermission;
        if (e.code != ExportException.noPermission || ask == null) rethrow;
        if (!await ask()) {
          return 'Storage access is needed to save to $musicFolder.';
        }
        await copy();
      }
      return 'Saved ${take.name} to $musicFolder.';
    } on ExportException catch (e) {
      return 'Cannot save to $musicFolder: ${e.message}';
    }
  }

  Future<void> _autoCopy(Take take) async {
    final message = await saveToMusic(take);
    // Success is the normal case and needs no word; a failure does.
    if (!message.startsWith('Saved')) notice.value = message;
  }

  void _onDevicesChanged() {
    // While a take runs the device list is refreshed by the lost-stream path.
    if (!isTakeActive && status == RecorderStatus.ready) {
      refreshDevices().then((_) {
        // The default input follows the routing; a chosen one may be gone,
        // or back after the engine fell back to another.
        if (device.id == 0 ||
            _sources[0]?.id != device.id ||
            !devices.any((d) => d.id == device.id)) {
          _openSources();
        }
      });
    }
  }

  int _lastRate = 0;
  void _onSettingsChanged() {
    // Only the sample rate needs a new stream; bit depth and layout apply per take.
    if (_lastRate != settings.sampleRate &&
        status == RecorderStatus.ready &&
        !isTakeActive) {
      _lastRate = settings.sampleRate;
      _openSources();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) _inBackground = true;
    if (state == AppLifecycleState.resumed) _inBackground = false;
    if (status == RecorderStatus.permissionBlocked) {
      // Back from the system settings, where access may have been granted.
      // (Asking while blocked shows no dialog, so this cannot loop.)
      if (state == AppLifecycleState.resumed) start();
      return;
    }
    if (status != RecorderStatus.ready && status != RecorderStatus.error) {
      return;
    }
    if (state == AppLifecycleState.paused && !isTakeActive) {
      // Release the microphone while nobody is looking at the meters.
      _timer?.cancel();
      engine.close();
    } else if (state == AppLifecycleState.resumed &&
        !isTakeActive &&
        (engine.state == EngineState.closed || !(_timer?.isActive ?? false))) {
      _openSources();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    settings.removeListener(_onSettingsChanged);
    _timer?.cancel();
    engine.close();
    elapsed.dispose();
    freeTime.dispose();
    lostTime.dispose();
    inputTaken.dispose();
    notice.dispose();
    meters.dispose();
    super.dispose();
  }
}
