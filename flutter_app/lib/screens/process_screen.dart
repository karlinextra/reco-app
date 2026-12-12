import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import '../audio/sample_player.dart';
import '../data/take.dart';
import '../data/take_processor.dart';
import '../data/take_repository.dart';
import '../data/tape_effect.dart';
import '../theme.dart';
import '../widgets/jog_wheel.dart';
import '../widgets/waveform.dart';

/// Non-destructive editor for one take: crop, tape colour, fades, normalise,
/// and a scratch mode whose performance can be recorded. Whatever is saved
/// becomes a new take; the original stays in the library.
class ProcessScreen extends StatefulWidget {
  const ProcessScreen({
    super.key,
    required this.take,
    required this.takes,
    required this.player,
    this.tempRoot,
  });

  final Take take;
  final TakeRepository takes;
  final SamplePlayer player;

  /// Where working files go; the app cache when null. Tests pass a folder.
  final Directory? tempRoot;

  @override
  State<ProcessScreen> createState() => _ProcessScreenState();
}

class _ProcessScreenState extends State<ProcessScreen> {
  /// Shortest selection the handles allow.
  static const _minSelectionSeconds = 0.1;
  static const _maxFadeSeconds = 5.0;

  /// One turn of the jog is this much audio: a 33⅓ rpm record.
  static const _secondsPerTurn = 1.8;
  static const _tick = Duration(milliseconds: 33);

  // Selection as fractions of the take, 0..1.
  double _start = 0;
  double _end = 1;
  double _fadeInSeconds = 0;
  double _fadeOutSeconds = 0;
  bool _normalize = false;
  TapePreset _tape = TapePreset.off;

  bool _saving = false;
  bool _rendering = false;
  bool _scratchMode = false;
  bool _capturing = false;
  bool _playing = false;

  /// Settings the loaded audio was rendered from; null when nothing is loaded.
  Object? _loadedKey;
  String? _capturePath;
  Directory? _workDir;
  Timer? _ticker;

  /// Player position in frames of the rendered selection. Drives the
  /// playhead and the jog without rebuilding the screen.
  final _position = ValueNotifier<double>(0);

  // Jog gesture: where the audio was when the finger landed, and how far the
  // finger has turned since.
  bool _jogHeld = false;
  double _jogOrigin = 0;
  double _jogTurned = 0;

  /// Set once the player belongs to the next screen (after a scratch take).
  bool _handedOver = false;

  Take get _take => widget.take;
  SamplePlayer get _player => widget.player;
  double get _totalSeconds => _take.frames / _take.sampleRate;
  double get _selectionSeconds => (_end - _start) * _totalSeconds;
  double get _minFraction => _totalSeconds <= 0
      ? 1
      : (_minSelectionSeconds / _totalSeconds).clamp(0.0, 1.0);
  double get _fadeLimit => (_selectionSeconds / 2).clamp(0.0, _maxFadeSeconds);
  bool get _loaded => _loadedKey != null;

  bool get _changed =>
      _start > 0 ||
      _end < 1 ||
      _fadeInSeconds > 0 ||
      _fadeOutSeconds > 0 ||
      _normalize ||
      _tape != TapePreset.off;

  ProcessParams get _params {
    final rate = _take.sampleRate;
    return ProcessParams(
      startFrame: (_start * _take.frames).round(),
      endFrame: (_end * _take.frames).round(),
      fadeInFrames: (_fadeInSeconds * rate).round(),
      fadeOutFrames: (_fadeOutSeconds * rate).round(),
      normalize: _normalize,
      tape: _tape,
    );
  }

  Object get _paramsKey =>
      (_start, _end, _fadeInSeconds, _fadeOutSeconds, _normalize, _tape);

  @override
  void initState() {
    super.initState();
    _ticker = Timer.periodic(_tick, (_) => _poll());
  }

  @override
  void dispose() {
    _ticker?.cancel();
    if (!_handedOver) {
      if (_capturing) _player.stopCapture();
      _player.unload();
    }
    _workDir?.delete(recursive: true).ignore();
    _position.dispose();
    super.dispose();
  }

  /// The core never calls back; read the transport at frame rate.
  void _poll() {
    if (!_loaded || _handedOver) return;
    _position.value = _player.position;
    // Playback ends by itself at the end of the selection.
    if (_player.playing != _playing && !_capturing) {
      setState(() => _playing = _player.playing);
    }
  }

  /// Working files of this screen. In the app cache on purpose: inside
  /// Recordings/ they would be "recovered" as crashed takes.
  Future<Directory> _dir() async {
    final dir = _workDir ??= Directory(
      '${(widget.tempRoot ?? await getTemporaryDirectory()).path}/reco_edit_${DateTime.now().microsecondsSinceEpoch}',
    );
    await dir.create(recursive: true);
    return dir;
  }

  void _unload() {
    _player.unload();
    _loadedKey = null;
    _playing = false;
    _jogHeld = false;
    _position.value = 0;
  }

  /// Every change to the settings goes through here: what is loaded no
  /// longer matches the screen, so it is dropped.
  void _edit(VoidCallback change) {
    if (_capturing) return;
    _unload();
    setState(change);
  }

  /// Renders the selection with the current settings and loads it into the
  /// player, unless that is what is loaded already.
  Future<bool> _ensureLoaded() async {
    final key = _paramsKey;
    if (_loadedKey == key) return true;
    if (_rendering) return false;
    setState(() => _rendering = true);
    try {
      final path = await widget.takes.renderPreview(
        _take,
        _params,
        await _dir(),
      );
      if (!mounted) return false;
      // Settings moved while rendering: this file is already out of date.
      if (key != _paramsKey) return false;
      if (!_player.load(path)) {
        _toast('Cannot play this take: ${_player.lastError}');
        return false;
      }
      _loadedKey = key;
      return true;
    } catch (e) {
      _toast('Cannot play this take: $e');
      return false;
    } finally {
      if (mounted) setState(() => _rendering = false);
    }
  }

  /// Moves whichever handle is closer to the finger.
  void _dragTo(double fraction) {
    final f = fraction.clamp(0.0, 1.0);
    _edit(() {
      if ((f - _start).abs() <= (f - _end).abs()) {
        _start = f.clamp(0.0, _end - _minFraction);
      } else {
        _end = f.clamp(_start + _minFraction, 1.0);
      }
      // Fades can never be longer than what is left of the take.
      _fadeInSeconds = _fadeInSeconds.clamp(0.0, _fadeLimit);
      _fadeOutSeconds = _fadeOutSeconds.clamp(0.0, _fadeLimit);
    });
  }

  Future<void> _togglePlay() async {
    if (_capturing || !await _ensureLoaded()) return;
    _player.setPlaying(!_player.playing);
    setState(() => _playing = _player.playing);
  }

  Future<void> _toggleScratchMode() async {
    setState(() => _scratchMode = !_scratchMode);
    // Have the audio ready, so the first touch of the jog already sounds.
    if (_scratchMode) await _ensureLoaded();
  }

  void _jogGrab() {
    if (!_loaded) {
      _ensureLoaded();
      return;
    }
    _jogHeld = true;
    _jogOrigin = _player.position;
    _jogTurned = 0;
    _player.scratch(held: true, targetFrame: _jogOrigin);
  }

  void _jogTurn(double radians) {
    if (!_jogHeld) return;
    _jogTurned += radians;
    final framesPerTurn = _secondsPerTurn * _player.sampleRate;
    _player.scratch(
      held: true,
      targetFrame: _jogOrigin + _jogTurned / (2 * math.pi) * framesPerTurn,
    );
  }

  void _jogRelease() {
    if (!_jogHeld) return;
    _jogHeld = false;
    _player.scratch(held: false);
  }

  /// Starts recording what the player outputs and sets the record spinning.
  Future<void> _startCapture() async {
    if (!await _ensureLoaded()) return;
    final path =
        '${(await _dir()).path}/scratch_${DateTime.now().microsecondsSinceEpoch}.wav';
    if (!_player.startCapture(path, _take.bitDepth)) {
      _toast('Cannot record: ${_player.lastError}');
      return;
    }
    _capturePath = path;
    _player.setPlaying(true);
    setState(() {
      _capturing = true;
      _playing = true;
    });
  }

  /// Stops the recording, files it as a new take and opens that take here.
  Future<void> _stopCapture() async {
    final frames = _player.stopCapture();
    _player.setPlaying(false);
    setState(() {
      _capturing = false;
      _playing = false;
      _saving = true;
    });
    try {
      if (frames == 0) throw StateError('nothing was recorded');
      final take = await widget.takes.importCapture(_take, _capturePath!);
      if (!mounted) return;
      _unload();
      _handedOver = true;
      _toast('Recorded ${take.name}');
      Navigator.pushReplacement(
        context,
        MaterialPageRoute<void>(
          builder: (_) => ProcessScreen(
            take: take,
            takes: widget.takes,
            player: _player,
            tempRoot: widget.tempRoot,
          ),
        ),
      );
    } catch (e) {
      if (mounted) setState(() => _saving = false);
      _toast('Could not save the recording: $e');
    }
  }

  Future<void> _save() async {
    _unload();
    setState(() => _saving = true);
    try {
      final result = await widget.takes.createProcessed(_take, _params);
      _toast('Saved ${result.name}');
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) setState(() => _saving = false);
      _toast('Could not save: $e');
    }
  }

  void _toast(String message) {
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    }
  }

  static String _clock(double seconds) {
    final whole = seconds.floor();
    final tenths = ((seconds - whole) * 10).floor();
    return '${(whole ~/ 60).toString().padLeft(2, '0')}:${(whole % 60).toString().padLeft(2, '0')}.$tenths';
  }

  @override
  Widget build(BuildContext context) {
    final total = _totalSeconds;
    final busy = _saving || _rendering;
    return Scaffold(
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                RecoSpace.xs,
                RecoSpace.s,
                RecoSpace.l,
                RecoSpace.s,
              ),
              child: Row(
                children: [
                  IconButton(
                    tooltip: 'Back',
                    icon: const Icon(Icons.arrow_back, color: RecoColors.white),
                    onPressed: _saving || _capturing
                        ? null
                        : () => Navigator.pop(context),
                  ),
                  const Text('Edit', style: RecoText.title),
                  const SizedBox(width: RecoSpace.m),
                  Expanded(
                    child: Text(
                      _take.name,
                      textAlign: TextAlign.right,
                      overflow: TextOverflow.ellipsis,
                      style: RecoText.label,
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(
                  RecoSpace.l,
                  RecoSpace.xs,
                  RecoSpace.l,
                  RecoSpace.l,
                ),
                children: [
                  Container(
                    height: 140,
                    color: RecoColors.panel,
                    child: LayoutBuilder(
                      builder: (context, box) => GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTapDown: (e) =>
                            _dragTo(e.localPosition.dx / box.maxWidth),
                        onHorizontalDragUpdate: (e) =>
                            _dragTo(e.localPosition.dx / box.maxWidth),
                        child: Semantics(
                          label:
                              'Selection from ${_clock(_start * total)} to ${_clock(_end * total)}',
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              WaveformView(
                                peaks: _take.peaks,
                                color: RecoColors.grey,
                              ),
                              CustomPaint(
                                painter: _SelectionPainter(
                                  start: _start,
                                  end: _end,
                                  fadeIn: total > 0
                                      ? _fadeInSeconds / total
                                      : 0,
                                  fadeOut: total > 0
                                      ? _fadeOutSeconds / total
                                      : 0,
                                  position: _position,
                                  // Frames in the loaded selection; 0 hides
                                  // the playhead.
                                  length: _loaded ? _player.length : 0,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: RecoSpace.s),
                  const Text(
                    'Drag on the waveform to set the start and end.',
                    style: RecoText.hint,
                  ),
                  const SizedBox(height: RecoSpace.l),
                  Row(
                    children: [
                      _Readout('Start', _clock(_start * total)),
                      _Readout('End', _clock(_end * total)),
                      _Readout('Length', _clock(_selectionSeconds)),
                    ],
                  ),
                  const SizedBox(height: RecoSpace.xl),
                  _SwitchKey(
                    label: 'Scratch',
                    detail: _scratchMode
                        ? 'Turn the record with a finger'
                        : 'Show the jog wheel',
                    on: _scratchMode,
                    onColor: RecoColors.blue,
                    onTap: _capturing ? null : _toggleScratchMode,
                  ),
                  if (_scratchMode) ...[
                    const SizedBox(height: RecoSpace.l),
                    Center(
                      child: JogWheel(
                        position: _position,
                        framesPerTurn: _secondsPerTurn * _take.sampleRate,
                        onGrab: _jogGrab,
                        onTurn: _jogTurn,
                        onRelease: _jogRelease,
                      ),
                    ),
                    const SizedBox(height: RecoSpace.m),
                    Text(
                      _capturing
                          ? 'Recording. Scratch, then press stop: the result opens as a new take.'
                          : 'Press play and drag the record. The red key records what you play.',
                      textAlign: TextAlign.center,
                      style: RecoText.hint,
                    ),
                  ],
                  const SizedBox(height: RecoSpace.xl),
                  _FadeSlider(
                    label: 'Fade in',
                    seconds: _fadeInSeconds,
                    max: _fadeLimit,
                    onChanged: (v) => _edit(() => _fadeInSeconds = v),
                  ),
                  _FadeSlider(
                    label: 'Fade out',
                    seconds: _fadeOutSeconds,
                    max: _fadeLimit,
                    onChanged: (v) => _edit(() => _fadeOutSeconds = v),
                  ),
                  const SizedBox(height: RecoSpace.m),
                  _SwitchKey(
                    label: 'Normalize',
                    detail:
                        'Peak to ${ProcessParams.normalizeTargetDb.toStringAsFixed(0)} dB',
                    on: _normalize,
                    onColor: RecoColors.white,
                    onTap: () => _edit(() => _normalize = !_normalize),
                  ),
                  const SizedBox(height: RecoSpace.xl),
                  const Text('Tape', style: RecoText.label),
                  const SizedBox(height: RecoSpace.s),
                  Row(
                    children: [
                      for (final preset in TapePreset.values) ...[
                        if (preset != TapePreset.values.first)
                          const SizedBox(width: RecoSpace.s),
                        Expanded(
                          child: _PresetKey(
                            label: preset.label,
                            selected: _tape == preset,
                            onTap: () => _edit(() => _tape = preset),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: RecoSpace.s),
                  Text(_tape.description, style: RecoText.hint),
                  const SizedBox(height: RecoSpace.xl),
                  const Text(
                    'Play lets you hear the selection exactly as it will be saved. '
                    'Saving creates a new take and keeps the original.',
                    style: RecoText.hint,
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                RecoSpace.l,
                RecoSpace.s,
                RecoSpace.l,
                RecoSpace.m,
              ),
              child: Row(
                children: [
                  _RoundKey(
                    semantics: _playing ? 'Pause' : 'Play',
                    busy: _rendering,
                    onTap: busy || _capturing ? null : _togglePlay,
                    child: Icon(
                      _playing ? Icons.pause : Icons.play_arrow,
                      size: 30,
                    ),
                  ),
                  if (_scratchMode) ...[
                    const SizedBox(width: RecoSpace.s),
                    _RoundKey(
                      semantics: _capturing
                          ? 'Stop recording'
                          : 'Record scratch',
                      accent: true,
                      onTap: busy
                          ? null
                          : (_capturing ? _stopCapture : _startCapture),
                      child: _capturing
                          ? const Icon(Icons.stop, size: 28)
                          : const Icon(Icons.fiber_manual_record, size: 26),
                    ),
                  ],
                  const SizedBox(width: RecoSpace.m),
                  Expanded(
                    child: _ActionKey(
                      label: _saving ? 'Saving…' : 'Save as new take',
                      busy: _saving,
                      onTap: busy || _capturing || !_changed ? null : _save,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Dims what will be cut, draws the two handles, the fade ramps and the
/// playhead.
class _SelectionPainter extends CustomPainter {
  _SelectionPainter({
    required this.start,
    required this.end,
    required this.fadeIn,
    required this.fadeOut,
    required this.position,
    required this.length,
  }) : super(repaint: position);

  final double start;
  final double end;
  final double fadeIn;
  final double fadeOut;
  final ValueNotifier<double> position;
  final int length;

  static const _handleWidth = 3.0;

  @override
  void paint(Canvas canvas, Size size) {
    final x0 = start * size.width;
    final x1 = end * size.width;
    final dim = Paint()..color = RecoColors.bg.withValues(alpha: 0.78);
    canvas.drawRect(Rect.fromLTRB(0, 0, x0, size.height), dim);
    canvas.drawRect(Rect.fromLTRB(x1, 0, size.width, size.height), dim);

    final ramp = Paint()
      ..color = RecoColors.warm
      ..strokeWidth = 2;
    if (fadeIn > 0) {
      canvas.drawLine(
        Offset(x0, size.height),
        Offset(x0 + fadeIn * size.width, 0),
        ramp,
      );
    }
    if (fadeOut > 0) {
      canvas.drawLine(
        Offset(x1 - fadeOut * size.width, 0),
        Offset(x1, size.height),
        ramp,
      );
    }

    final handle = Paint()..color = RecoColors.red;
    canvas.drawRect(Rect.fromLTWH(x0, 0, _handleWidth, size.height), handle);
    canvas.drawRect(
      Rect.fromLTWH(x1 - _handleWidth, 0, _handleWidth, size.height),
      handle,
    );
    // Grip tabs make the handles look draggable.
    canvas.drawRect(Rect.fromLTWH(x0, 0, 12, 12), handle);
    canvas.drawRect(Rect.fromLTWH(x1 - 12, size.height - 12, 12, 12), handle);

    // Playhead: the loaded audio is the selection, so it runs from x0 to x1.
    if (length > 0) {
      final x = x0 + (position.value / length).clamp(0.0, 1.0) * (x1 - x0);
      canvas.drawRect(
        Rect.fromLTWH(x - 1, 0, 2, size.height),
        Paint()..color = RecoColors.white,
      );
    }
  }

  @override
  bool shouldRepaint(_SelectionPainter old) =>
      old.start != start ||
      old.end != end ||
      old.fadeIn != fadeIn ||
      old.fadeOut != fadeOut ||
      old.length != length;
}

class _Readout extends StatelessWidget {
  const _Readout(this.label, this.value);
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Expanded(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: RecoText.label),
        const SizedBox(height: 2),
        Text(
          value,
          style: RecoText.value.copyWith(
            fontSize: 20,
            fontWeight: FontWeight.w700,
            color: RecoColors.white,
          ),
        ),
      ],
    ),
  );
}

class _FadeSlider extends StatelessWidget {
  const _FadeSlider({
    required this.label,
    required this.seconds,
    required this.max,
    required this.onChanged,
  });

  final String label;
  final double seconds;
  final double max;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      SizedBox(width: 64, child: Text(label, style: RecoText.label)),
      Expanded(
        child: Semantics(
          label: label,
          child: Slider(
            value: seconds.clamp(0.0, max),
            max: max <= 0 ? 1 : max,
            onChanged: max <= 0 ? null : onChanged,
          ),
        ),
      ),
      SizedBox(
        width: 44,
        child: Text(
          '${seconds.toStringAsFixed(1)} s',
          textAlign: TextAlign.right,
          style: RecoText.value.copyWith(color: RecoColors.white),
        ),
      ),
    ],
  );
}

/// A full-width on/off key: caption on the left, detail on the right.
class _SwitchKey extends StatelessWidget {
  const _SwitchKey({
    required this.label,
    required this.detail,
    required this.on,
    required this.onColor,
    required this.onTap,
  });

  final String label;
  final String detail;
  final bool on;
  final Color onColor;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    toggled: on,
    label: label,
    child: GestureDetector(
      onTap: onTap,
      child: Container(
        height: 52,
        padding: const EdgeInsets.symmetric(horizontal: RecoSpace.l),
        decoration: BoxDecoration(
          color: on ? onColor : RecoColors.panel,
          border: Border.all(color: on ? onColor : RecoColors.line),
        ),
        child: Row(
          children: [
            ExcludeSemantics(
              child: Text(
                label,
                style: RecoText.key.copyWith(
                  color: on ? Colors.black : RecoColors.white,
                ),
              ),
            ),
            const SizedBox(width: RecoSpace.m),
            Expanded(
              child: Text(
                detail,
                textAlign: TextAlign.right,
                overflow: TextOverflow.ellipsis,
                style: RecoText.label.copyWith(
                  color: on ? Colors.black87 : RecoColors.grey,
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

/// One of the mutually exclusive tape preset keys.
class _PresetKey extends StatelessWidget {
  const _PresetKey({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: selected,
    label: 'Tape $label',
    child: GestureDetector(
      onTap: onTap,
      child: Container(
        height: 48,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? RecoColors.warm : RecoColors.panel,
          border: Border.all(
            color: selected ? RecoColors.warm : RecoColors.line,
          ),
        ),
        child: ExcludeSemantics(
          child: Text(
            label,
            style: RecoText.key.copyWith(
              color: selected ? Colors.black : RecoColors.white,
            ),
          ),
        ),
      ),
    ),
  );
}

/// Round transport key: play / pause, and record in scratch mode.
class _RoundKey extends StatelessWidget {
  const _RoundKey({
    required this.semantics,
    required this.onTap,
    required this.child,
    this.accent = false,
    this.busy = false,
  });

  final String semantics;
  final VoidCallback? onTap;
  final Widget child;

  /// Red: this key records.
  final bool accent;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    final ink = !enabled && !busy
        ? RecoColors.line
        : (accent ? RecoColors.red : RecoColors.white);
    return Semantics(
      button: true,
      enabled: enabled,
      label: semantics,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          width: 56,
          height: 56,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: RecoColors.panel,
            border: Border.all(color: ink, width: 2),
          ),
          child: busy
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: RecoColors.white,
                  ),
                )
              : IconTheme(
                  data: IconThemeData(color: ink),
                  child: child,
                ),
        ),
      ),
    );
  }
}

class _ActionKey extends StatelessWidget {
  const _ActionKey({
    required this.label,
    required this.onTap,
    this.busy = false,
  });

  final String label;
  final VoidCallback? onTap;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          height: 56,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: enabled ? RecoColors.red : RecoColors.panel,
            border: Border.all(
              color: enabled ? RecoColors.red : RecoColors.line,
              width: 2,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (busy) ...[
                const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: RecoColors.white,
                  ),
                ),
                const SizedBox(width: RecoSpace.s),
              ],
              Flexible(
                child: ExcludeSemantics(
                  child: Text(
                    label,
                    overflow: TextOverflow.ellipsis,
                    style: RecoText.key.copyWith(
                      color: enabled || busy ? Colors.white : RecoColors.grey,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
