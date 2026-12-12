import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';
import 'package:path_provider/path_provider.dart';

import '../data/take.dart';
import '../data/take_processor.dart';
import '../data/tape_effect.dart';
import '../data/take_repository.dart';
import '../theme.dart';
import '../widgets/waveform.dart';

/// Non-destructive editor for one take: crop, tape colour, fades, normalise.
/// Saving renders a new take; the original stays in the library.
class ProcessScreen extends StatefulWidget {
  const ProcessScreen({super.key, required this.take, required this.takes});

  final Take take;
  final TakeRepository takes;

  @override
  State<ProcessScreen> createState() => _ProcessScreenState();
}

class _ProcessScreenState extends State<ProcessScreen> {
  /// Shortest selection the handles allow, as a fraction guard in seconds.
  static const _minSelectionSeconds = 0.1;
  static const _maxFadeSeconds = 5.0;

  final _player = AudioPlayer();
  StreamSubscription<PlayerState>? _stateSub;

  // Selection as fractions of the take, 0..1.
  double _start = 0;
  double _end = 1;
  double _fadeInSeconds = 0;
  double _fadeOutSeconds = 0;
  bool _normalize = false;
  TapePreset _tape = TapePreset.off;
  bool _saving = false;

  // Rendered preview: which settings it was made from, and where it lives.
  bool _rendering = false;
  Object? _previewKey;
  Directory? _previewDirCache;

  Take get _take => widget.take;
  double get _totalSeconds => _take.frames / _take.sampleRate;
  double get _selectionSeconds => (_end - _start) * _totalSeconds;
  double get _minFraction => _totalSeconds <= 0
      ? 1
      : (_minSelectionSeconds / _totalSeconds).clamp(0.0, 1.0);

  bool get _changed =>
      _start > 0 ||
      _end < 1 ||
      _fadeInSeconds > 0 ||
      _fadeOutSeconds > 0 ||
      _normalize ||
      _tape != TapePreset.off;

  @override
  void initState() {
    super.initState();
    _stateSub = _player.playerStateStream.listen((state) {
      if (state.processingState == ProcessingState.completed) {
        _player.pause();
        _player.seek(Duration.zero);
      }
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _stateSub?.cancel();
    _player.dispose();
    _previewDirCache?.delete(recursive: true).ignore();
    super.dispose();
  }

  /// Moves whichever handle is closer to the finger.
  void _dragTo(double fraction) {
    final f = fraction.clamp(0.0, 1.0);
    _player.stop();
    setState(() {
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

  double get _fadeLimit => (_selectionSeconds / 2).clamp(0.0, _maxFadeSeconds);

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

  /// Identifies the current settings, to know when a rendered preview is stale.
  Object get _paramsKey =>
      (_start, _end, _fadeInSeconds, _fadeOutSeconds, _normalize, _tape);

  /// Every change to the settings goes through here: what is playing no
  /// longer matches the screen, so it stops.
  void _edit(VoidCallback change) {
    _player.stop();
    setState(change);
  }

  Future<Directory> _previewDir() async => _previewDirCache ??= Directory(
    '${(await getTemporaryDirectory()).path}/reco_preview',
  );

  /// Plays the selection exactly as it would be saved. The result is rendered
  /// to a temporary file first and reused until a setting changes.
  Future<void> _togglePreview() async {
    if (_rendering) return;
    try {
      if (_player.playing) {
        await _player.pause();
        return;
      }
      final key = _paramsKey;
      if (key != _previewKey) {
        setState(() => _rendering = true);
        final dir = await _previewDir();
        if (await dir.exists()) await dir.delete(recursive: true);
        final path = await widget.takes.renderPreview(_take, _params, dir);
        if (!mounted) return;
        // Settings moved while rendering: this file is already out of date.
        if (key != _paramsKey) return;
        await _player.setFilePath(path);
        _previewKey = key;
      }
      _player.play();
    } catch (e) {
      _toast('Cannot play this take: $e');
    } finally {
      if (mounted) setState(() => _rendering = false);
    }
  }

  Future<void> _save() async {
    await _player.stop();
    setState(() => _saving = true);
    try {
      final result = await widget.takes.createProcessed(_take, _params);
      if (mounted) Navigator.pop(context, result);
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
    return Scaffold(
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 6, 16, 6),
              child: Row(
                children: [
                  IconButton(
                    tooltip: 'Back',
                    icon: const Icon(Icons.arrow_back, color: RecoColors.white),
                    onPressed: _saving ? null : () => Navigator.pop(context),
                  ),
                  const Text(
                    'PROCESS',
                    style: TextStyle(
                      fontFamily: monoFont,
                      fontSize: 18,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 4,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      _take.name,
                      textAlign: TextAlign.right,
                      overflow: TextOverflow.ellipsis,
                      style: monoLabel,
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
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
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'DRAG ON THE WAVEFORM TO SET START AND END',
                    style: monoLabel,
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      _Readout('START', _clock(_start * total)),
                      _Readout('END', _clock(_end * total)),
                      _Readout('LENGTH', _clock(_selectionSeconds)),
                    ],
                  ),
                  const SizedBox(height: 20),
                  _FadeSlider(
                    label: 'FADE IN',
                    seconds: _fadeInSeconds,
                    max: _fadeLimit,
                    onChanged: (v) => _edit(() => _fadeInSeconds = v),
                  ),
                  _FadeSlider(
                    label: 'FADE OUT',
                    seconds: _fadeOutSeconds,
                    max: _fadeLimit,
                    onChanged: (v) => _edit(() => _fadeOutSeconds = v),
                  ),
                  const SizedBox(height: 12),
                  Semantics(
                    button: true,
                    toggled: _normalize,
                    label: 'Normalize',
                    child: GestureDetector(
                      onTap: () => _edit(() => _normalize = !_normalize),
                      child: Container(
                        height: 52,
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        decoration: BoxDecoration(
                          color: _normalize
                              ? RecoColors.white
                              : RecoColors.panel,
                          border: Border.all(
                            color: _normalize
                                ? RecoColors.white
                                : RecoColors.line,
                          ),
                        ),
                        child: Row(
                          children: [
                            ExcludeSemantics(
                              child: Text(
                                'NORMALIZE',
                                style: monoLabel.copyWith(
                                  fontSize: 13,
                                  color: _normalize
                                      ? Colors.black
                                      : RecoColors.white,
                                ),
                              ),
                            ),
                            const Spacer(),
                            Text(
                              'PEAK TO ${ProcessParams.normalizeTargetDb.toStringAsFixed(0)} DB',
                              style: monoLabel.copyWith(
                                color: _normalize
                                    ? Colors.black
                                    : RecoColors.grey,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),
                  const Text('TAPE', style: monoLabel),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      for (final preset in TapePreset.values) ...[
                        if (preset != TapePreset.values.first)
                          const SizedBox(width: 6),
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
                  const SizedBox(height: 6),
                  Text(
                    _tape.description,
                    style: const TextStyle(
                      fontSize: 12,
                      color: RecoColors.grey,
                    ),
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    'Preview plays the selection exactly as it will be saved. '
                    'Saving creates a new take and keeps the original.',
                    style: TextStyle(fontSize: 12, color: RecoColors.grey),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Row(
                children: [
                  Expanded(
                    child: _ActionKey(
                      label: _rendering
                          ? 'WAIT…'
                          : _player.playing
                          ? 'PAUSE'
                          : 'PREVIEW',
                      busy: _rendering,
                      icon: _player.playing ? Icons.pause : Icons.play_arrow,
                      onTap: _saving ? null : _togglePreview,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    flex: 2,
                    child: _ActionKey(
                      label: _saving ? 'SAVING…' : 'SAVE AS NEW TAKE',
                      icon: Icons.check,
                      primary: true,
                      busy: _saving,
                      onTap: _saving || !_changed ? null : _save,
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

/// Dims what will be cut, draws the two handles and the fade ramps.
class _SelectionPainter extends CustomPainter {
  _SelectionPainter({
    required this.start,
    required this.end,
    required this.fadeIn,
    required this.fadeOut,
  });

  final double start;
  final double end;
  final double fadeIn;
  final double fadeOut;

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
  }

  @override
  bool shouldRepaint(_SelectionPainter old) =>
      old.start != start ||
      old.end != end ||
      old.fadeIn != fadeIn ||
      old.fadeOut != fadeOut;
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
            style: monoLabel.copyWith(
              color: selected ? Colors.black : RecoColors.white,
            ),
          ),
        ),
      ),
    ),
  );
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
        Text(label, style: monoLabel),
        const SizedBox(height: 2),
        Text(
          value,
          style: const TextStyle(
            fontFamily: monoFont,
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
      SizedBox(width: 76, child: Text(label, style: monoLabel)),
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
        width: 52,
        child: Text(
          '${seconds.toStringAsFixed(1)} S',
          textAlign: TextAlign.right,
          style: monoLabel.copyWith(color: RecoColors.white),
        ),
      ),
    ],
  );
}

class _ActionKey extends StatelessWidget {
  const _ActionKey({
    required this.label,
    required this.icon,
    required this.onTap,
    this.primary = false,
    this.busy = false,
  });

  final String label;
  final IconData icon;
  final VoidCallback? onTap;
  final bool primary;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    final fill = primary && enabled ? RecoColors.red : RecoColors.panel;
    final ink = enabled || busy ? RecoColors.white : RecoColors.line;
    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          height: 56,
          decoration: BoxDecoration(
            color: fill,
            border: Border.all(
              color: primary && enabled ? RecoColors.red : ink,
              width: 2,
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (busy)
                const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: RecoColors.white,
                  ),
                )
              else
                Icon(icon, color: ink, size: 20),
              const SizedBox(width: 8),
              Flexible(
                child: ExcludeSemantics(
                  child: Text(
                    label,
                    overflow: TextOverflow.ellipsis,
                    style: monoLabel.copyWith(color: ink, fontSize: 12),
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
