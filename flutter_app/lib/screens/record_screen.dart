import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart'
    show openAppSettings;

import '../audio/audio_engine.dart';
import '../audio/platform_bridge.dart';
import '../data/settings.dart';
import '../state/recorder_controller.dart';
import '../theme.dart';
import '../widgets/mixer.dart';
import '../widgets/reco_mark.dart';
import '../widgets/segment_meter.dart';
import '../widgets/waveform.dart';

class RecordScreen extends StatelessWidget {
  const RecordScreen({super.key, required this.controller});

  final RecorderController controller;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: ListenableBuilder(
        listenable: controller,
        builder: (context, _) => Padding(
          padding: const EdgeInsets.fromLTRB(
            RecoSpace.l,
            RecoSpace.s,
            RecoSpace.l,
            RecoSpace.s,
          ),
          child: Column(
            children: [
              Expanded(
                child: _FitOrScroll(
                  child: Column(
                    children: [
                      _Header(controller),
                      const SizedBox(height: RecoSpace.m),
                      _MasterBlock(controller),
                      const SizedBox(height: RecoSpace.m),
                      Expanded(
                        child: switch (controller.status) {
                          RecorderStatus.ready => MixerStrips(controller),
                          RecorderStatus.starting => const Center(
                            child: CircularProgressIndicator(),
                          ),
                          RecorderStatus.needsPermission => _Notice(
                            icon: Icons.mic_off,
                            text: 'Reco needs microphone access to record.',
                            action: 'Allow microphone',
                            onAction: controller.start,
                          ),
                          RecorderStatus.permissionBlocked => const _Notice(
                            icon: Icons.mic_off,
                            text:
                                'Microphone access is blocked. Enable it in the app settings.',
                            action: 'Open settings',
                            onAction: openAppSettings,
                          ),
                          RecorderStatus.error => _Notice(
                            icon: Icons.error_outline,
                            text: controller.errorMessage.isEmpty
                                ? 'Cannot open the audio input.'
                                : controller.errorMessage,
                            action: 'Retry',
                            onAction: controller.start,
                          ),
                        },
                      ),
                    ],
                  ),
                ),
              ),
              // Outside the scrolling part: record and stop are always in
              // reach, however short the screen.
              const SizedBox(height: RecoSpace.m),
              _Transport(controller),
            ],
          ),
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header(this.controller);
  final RecorderController controller;

  @override
  Widget build(BuildContext context) {
    final device = controller.device;
    return Row(
      children: [
        const RecoWordmark(),
        const SizedBox(width: RecoSpace.l),
        // Takes the rest of the row and pins the selector to the right edge.
        Expanded(
          child: Align(
            alignment: Alignment.centerRight,
            child: Semantics(
              button: true,
              label: 'Input device: ${device.label}',
              child: InkWell(
                onTap: controller.isTakeActive
                    ? null
                    : () => _showDevicePicker(context, controller),
                child: Container(
                  height: 44,
                  padding: const EdgeInsets.only(
                    left: RecoSpace.m,
                    right: RecoSpace.xs,
                  ),
                  decoration: BoxDecoration(
                    border: Border.all(color: RecoColors.line),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        deviceIcon(device.kind),
                        size: 16,
                        color: RecoColors.grey,
                      ),
                      const SizedBox(width: RecoSpace.s),
                      Flexible(
                        child: ExcludeSemantics(
                          child: Text(
                            device.label,
                            overflow: TextOverflow.ellipsis,
                            style: RecoText.key,
                          ),
                        ),
                      ),
                      const Icon(
                        Icons.arrow_drop_down,
                        size: 20,
                        color: RecoColors.grey,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

void _showDevicePicker(BuildContext context, RecorderController controller) {
  controller.refreshDevices();
  showModalBottomSheet<void>(
    context: context,
    shape: const RoundedRectangleBorder(),
    builder: (context) => SafeArea(
      child: ListenableBuilder(
        listenable: controller,
        builder: (context, _) => ListView(
          shrinkWrap: true,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: Text('Input device', style: RecoText.label),
            ),
            for (final InputDevice d in controller.devices)
              ListTile(
                leading: Icon(deviceIcon(d.kind), color: RecoColors.grey),
                title: Text(d.label),
                subtitle: d.channelCounts.isEmpty
                    ? null
                    : Text(
                        'up to ${d.channelCounts.reduce((a, b) => a > b ? a : b)} ch',
                        style: const TextStyle(color: RecoColors.grey),
                      ),
                trailing: d.id == controller.device.id
                    ? const Icon(Icons.check, color: RecoColors.red)
                    : null,
                onTap: () {
                  controller.selectDevice(d);
                  Navigator.pop(context);
                },
              ),
          ],
        ),
      ),
    ),
  );
}

/// Master section: transport status, timer, take name, format, master meter.
/// Dark while idle with only the status lamp lit; solid red while a take is
/// being recorded, so the state reads from across the room.
class _MasterBlock extends StatelessWidget {
  const _MasterBlock(this.controller);
  final RecorderController controller;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final settings = c.settings;
    final live = c.isRecording;
    final ink = live ? Colors.white : RecoColors.white;
    final dim = live ? Colors.white70 : RecoColors.grey;
    final format = c.sampleRate == 0
        ? '--'
        : '${AppSettings.sampleRateLabel(c.sampleRate)} · ${AppSettings.bitDepthLabel(settings.bitDepth)} · ${settings.fileMode == FileMode.mix ? 'stereo mix' : '${c.strips.length} tracks'}';
    return AnimatedContainer(
      duration: const Duration(milliseconds: 150),
      padding: const EdgeInsets.all(RecoSpace.m),
      decoration: BoxDecoration(
        color: live ? RecoColors.red : RecoColors.panel,
        border: Border.all(
          color: live || c.isPaused ? RecoColors.red : RecoColors.line,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _StatusBadge(recording: c.isRecording, paused: c.isPaused),
              const SizedBox(width: RecoSpace.s),
              Expanded(
                child: Text(
                  format,
                  textAlign: TextAlign.right,
                  overflow: TextOverflow.ellipsis,
                  style: RecoText.value.copyWith(color: dim),
                ),
              ),
            ],
          ),
          const SizedBox(height: RecoSpace.xs),
          ValueListenableBuilder<Duration>(
            valueListenable: c.elapsed,
            builder: (context, elapsed, _) => FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text(
                    formatDuration(elapsed),
                    style: TextStyle(
                      fontFeatures: tabularFigures,
                      fontSize: 46,
                      height: 1.1,
                      fontWeight: FontWeight.w700,
                      color: c.isTakeActive ? ink : dim,
                    ),
                  ),
                  Text(
                    '.${elapsed.inMilliseconds.remainder(1000) ~/ 100}',
                    style: TextStyle(
                      fontFeatures: tabularFigures,
                      fontSize: 22,
                      color: dim,
                    ),
                  ),
                ],
              ),
            ),
          ),
          Semantics(
            button: true,
            label: 'Take name ${c.takeName}, tap to rename',
            child: InkWell(
              onTap: c.isTakeActive ? null : () => _renameNextTake(context, c),
              child: SizedBox(
                height: 36,
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        c.takeName,
                        overflow: TextOverflow.ellipsis,
                        style: RecoText.name.copyWith(color: ink),
                      ),
                    ),
                    if (!c.isTakeActive) ...[
                      const SizedBox(width: RecoSpace.s),
                      Icon(Icons.edit, size: 14, color: dim),
                    ],
                    const SizedBox(width: RecoSpace.s),
                    Expanded(
                      child: _TakeStatus(controller: c, live: live),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: RecoSpace.s),
          Container(
            color: RecoColors.bg,
            padding: const EdgeInsets.all(RecoSpace.m),
            child: Column(
              children: [
                // The master, left over right.
                SizedBox(
                  height: 22,
                  child: WaveformView(
                    peaks: c.meters.waveformLeft,
                    repaint: c.meters,
                  ),
                ),
                const SizedBox(height: 2),
                SizedBox(
                  height: 22,
                  child: WaveformView(
                    peaks: c.meters.waveformRight,
                    repaint: c.meters,
                  ),
                ),
                const SizedBox(height: RecoSpace.m),
                // Caption on the left, level readout pinned to the right.
                Row(
                  children: [
                    const Text('Master', style: RecoText.label),
                    const Spacer(),
                    ListenableBuilder(
                      listenable: c.meters,
                      builder: (context, _) => Text(
                        c.meters.masterDb <= Meters.minDb
                            ? '-∞ dB'
                            : '${c.meters.masterDb.toStringAsFixed(0)} dB',
                        style: RecoText.value.copyWith(color: RecoColors.white),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: RecoSpace.xs),
                SizedBox(
                  height: 12,
                  child: SegmentMeter(
                    meters: c.meters,
                    axis: Axis.horizontal,
                    segments: 40,
                  ),
                ),
                const SizedBox(height: RecoSpace.xs),
                const Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('-60', style: RecoText.value),
                    Text('-48', style: RecoText.value),
                    Text('-36', style: RecoText.value),
                    Text('-24', style: RecoText.value),
                    Text('-12', style: RecoText.value),
                    Text('0', style: RecoText.value),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

Future<void> _renameNextTake(
  BuildContext context,
  RecorderController controller,
) async {
  final name = await showNameDialog(
    context,
    title: 'Take name',
    initial: controller.takeName,
  );
  if (name != null) controller.renameNextTake(name);
}

/// Shared by the record and library screens.
Future<String?> showNameDialog(
  BuildContext context, {
  required String title,
  required String initial,
}) {
  final field = TextEditingController(text: initial);
  return showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      shape: const RoundedRectangleBorder(),
      title: Text(title),
      content: TextField(
        controller: field,
        autofocus: true,
        maxLength: 60,
        onSubmitted: (v) => Navigator.pop(context, v),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, field.text),
          child: const Text('Save'),
        ),
      ],
    ),
  );
}

/// Status lamp and word: a steady red lamp when ready, a blinking white one
/// on the red block while recording, a blinking red square while paused.
class _StatusBadge extends StatefulWidget {
  const _StatusBadge({required this.recording, required this.paused});
  final bool recording;
  final bool paused;

  @override
  State<_StatusBadge> createState() => _StatusBadgeState();
}

class _StatusBadgeState extends State<_StatusBadge>
    with SingleTickerProviderStateMixin {
  late final AnimationController _blink = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 600),
  );

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(_StatusBadge old) {
    super.didUpdateWidget(old);
    _sync();
  }

  void _sync() {
    if (widget.recording || widget.paused) {
      if (!_blink.isAnimating) _blink.repeat(reverse: true);
    } else {
      _blink.stop();
      _blink.value = 0;
    }
  }

  @override
  void dispose() {
    _blink.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final active = widget.recording || widget.paused;
    final label = widget.recording
        ? 'REC'
        : (widget.paused ? 'PAUSED' : 'READY');
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Steady while recording would hide a frozen app; blink like hardware does.
        FadeTransition(
          opacity: Tween(begin: 1.0, end: active ? 0.15 : 1.0).animate(_blink),
          child: Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(
              color: widget.recording ? Colors.white : RecoColors.red,
              shape: widget.paused ? BoxShape.rectangle : BoxShape.circle,
            ),
          ),
        ),
        const SizedBox(width: RecoSpace.s),
        Text(
          label,
          // Capitals on purpose: this is the lamp of a hardware recorder.
          style: RecoText.key.copyWith(
            fontWeight: FontWeight.w700,
            letterSpacing: 1.6,
            color: widget.recording ? Colors.white : RecoColors.white,
          ),
        ),
      ],
    );
  }
}

/// A stop block on the left, one round key in the middle. The round key is the red
/// record dot while idle or paused and turns into pause while recording.
class _Transport extends StatelessWidget {
  const _Transport(this.controller);
  final RecorderController controller;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final ready = c.status == RecorderStatus.ready;
    final recording = c.isRecording;
    return SizedBox(
      height: 92,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          _StopKey(
            enabled: c.isTakeActive,
            onTap: () async {
              final messenger = ScaffoldMessenger.of(context);
              final take = await c.stopRecording();
              if (take != null) {
                messenger.showSnackBar(
                  SnackBar(content: Text('Saved ${take.name}')),
                );
              }
            },
          ),
          Semantics(
            button: true,
            enabled: ready,
            label: recording
                ? 'Pause recording'
                : (c.isPaused ? 'Resume recording' : 'Start recording'),
            child: GestureDetector(
              onTap: !ready
                  ? null
                  : () => c.isTakeActive ? c.togglePause() : c.startRecording(),
              child: Container(
                width: 84,
                height: 84,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: RecoColors.panel,
                  border: Border.all(
                    color: !ready
                        ? RecoColors.line
                        : (recording ? RecoColors.red : RecoColors.white),
                    width: 3,
                  ),
                ),
                alignment: Alignment.center,
                child: recording
                    ? const Icon(Icons.pause, size: 44, color: RecoColors.white)
                    : Container(
                        width: 52,
                        height: 52,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: ready ? RecoColors.red : RecoColors.line,
                        ),
                      ),
              ),
            ),
          ),
          // Keeps the round key centred now that pause lives inside it.
          const SizedBox(width: _StopKey.size),
        ],
      ),
    );
  }
}

/// Stop: a plain filled block, the shape of the stop symbol itself.
class _StopKey extends StatelessWidget {
  const _StopKey({required this.enabled, required this.onTap});

  final bool enabled;
  final VoidCallback onTap;

  static const size = 52.0;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    enabled: enabled,
    label: 'Stop',
    child: GestureDetector(
      onTap: enabled ? onTap : null,
      child: Container(
        width: size,
        height: size,
        color: enabled ? RecoColors.white : RecoColors.line,
      ),
    ),
  );
}

class _Notice extends StatelessWidget {
  const _Notice({
    required this.icon,
    required this.text,
    required this.action,
    required this.onAction,
  });

  final IconData icon;
  final String text;
  final String action;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 40, color: RecoColors.grey),
          const SizedBox(height: 12),
          Text(
            text,
            textAlign: TextAlign.center,
            style: const TextStyle(color: RecoColors.white),
          ),
          const SizedBox(height: 16),
          OutlinedButton(onPressed: onAction, child: Text(action)),
        ],
      ),
    ),
  );
}

/// Lets the part of the record screen above the transport fill the space it
/// has, but on short screens (small phones, split-screen) keeps a usable
/// minimum height and scrolls it instead of squashing the meters.
class _FitOrScroll extends StatelessWidget {
  const _FitOrScroll({required this.child});
  final Widget child;

  // Enough for the header, the master block and a mixer whose faders still
  // have room to travel.
  static const _minHeight = 660.0;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) => box.maxHeight >= _minHeight
        ? child
        : SingleChildScrollView(
            child: SizedBox(height: _minHeight, child: child),
          ),
  );
}

/// Right side of the take name row: audio lost so far, then who has the
/// microphone or else how much recording time the storage still holds.
/// Warnings are amber; on the red block of a running take every word is
/// white.
class _TakeStatus extends StatelessWidget {
  const _TakeStatus({required this.controller, required this.live});

  final RecorderController controller;
  final bool live;

  /// Shorter losses are not worth a word.
  static const _minLost = Duration(milliseconds: 100);

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      controller.freeTime,
      controller.lostTime,
      controller.inputTaken,
    ]),
    builder: (context, _) {
      final lost = controller.lostTime.value;
      final taken = controller.inputTaken.value;
      final left = controller.freeTime.value;
      final parts = <(String, bool)>[
        if (controller.isTakeActive && lost >= _minLost)
          ('Lost ${(lost.inMilliseconds / 1000).toStringAsFixed(1)} s', true),
        if (taken == InputTaken.call)
          ('Mic taken by a call', true)
        else if (taken == InputTaken.otherApp)
          ('Mic taken by another app', true)
        else if (left != null)
          (
            '${formatTimeLeft(left)} left',
            left < RecorderController.lowStorageTime,
          ),
      ];
      if (parts.isEmpty) return const SizedBox.shrink();
      final text = parts.map((p) => p.$1).join(' · ');
      final warn = parts.any((p) => p.$2);
      return Semantics(
        liveRegion: warn,
        label: text,
        excludeSemantics: true,
        child: Text(
          text,
          textAlign: TextAlign.right,
          overflow: TextOverflow.ellipsis,
          style: RecoText.value.copyWith(
            color: live
                ? Colors.white
                : (warn ? RecoColors.warm : RecoColors.grey),
          ),
        ),
      );
    },
  );
}

/// "2 h 05 min", "42 min", "<1 min".
String formatTimeLeft(Duration d) {
  if (d.inMinutes < 1) return '<1 min';
  if (d.inHours < 1) return '${d.inMinutes} min';
  final minutes = d.inMinutes.remainder(60).toString().padLeft(2, '0');
  return '${d.inHours} h $minutes min';
}
