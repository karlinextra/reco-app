import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart'
    show openAppSettings;

import '../audio/platform_bridge.dart';
import '../data/settings.dart';
import '../state/recorder_controller.dart';
import '../theme.dart';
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
        builder: (context, _) => _FitOrScroll(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
            child: Column(
              children: [
                _Header(controller),
                const SizedBox(height: 8),
                _MasterBlock(controller),
                const SizedBox(height: 8),
                Expanded(
                  child: switch (controller.status) {
                    RecorderStatus.ready => _ChannelStrips(controller),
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
                const SizedBox(height: 8),
                _Transport(controller),
              ],
            ),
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
        Container(width: 10, height: 10, color: RecoColors.red),
        const SizedBox(width: 8),
        const Text(
          'RECO',
          style: TextStyle(
            fontFamily: monoFont,
            fontSize: 18,
            fontWeight: FontWeight.w900,
            letterSpacing: 4,
            color: RecoColors.white,
          ),
        ),
        const Spacer(),
        Flexible(
          flex: 4,
          child: Semantics(
            button: true,
            label: 'Input device: ${device.label}',
            child: InkWell(
              onTap: controller.isTakeActive
                  ? null
                  : () => _showDevicePicker(context, controller),
              child: Container(
                height: 44,
                padding: const EdgeInsets.symmetric(horizontal: 10),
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
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        device.label.toUpperCase(),
                        overflow: TextOverflow.ellipsis,
                        style: monoLabel.copyWith(color: RecoColors.white),
                      ),
                    ),
                    const Icon(
                      Icons.arrow_drop_down,
                      size: 18,
                      color: RecoColors.grey,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

IconData deviceIcon(String kind) => switch (kind) {
  'usb' => Icons.usb,
  'bluetooth' => Icons.bluetooth,
  'wired' => Icons.headset_mic,
  _ => Icons.mic,
};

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
              child: Text('INPUT DEVICE', style: monoLabel),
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

/// Red master section: transport status, take name, timer, format, master meter.
class _MasterBlock extends StatelessWidget {
  const _MasterBlock(this.controller);
  final RecorderController controller;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final settings = c.settings;
    final format = c.sampleRate == 0
        ? '--'
        : '${AppSettings.sampleRateLabel(c.sampleRate)} · ${AppSettings.bitDepthLabel(settings.bitDepth)} · ${c.channels.length} CH';
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
      color: RecoColors.red,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _StatusBadge(recording: c.isRecording, paused: c.isPaused),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  format.toUpperCase(),
                  textAlign: TextAlign.right,
                  overflow: TextOverflow.ellipsis,
                  style: monoLabel.copyWith(color: Colors.white),
                ),
              ),
            ],
          ),
          const SizedBox(height: 2),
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
                    style: const TextStyle(
                      fontFamily: monoFont,
                      fontSize: 46,
                      height: 1.1,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                  Text(
                    '.${elapsed.inMilliseconds.remainder(1000) ~/ 100}',
                    style: const TextStyle(
                      fontFamily: monoFont,
                      fontSize: 22,
                      color: Colors.white70,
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
                height: 32,
                child: Row(
                  children: [
                    const Icon(Icons.music_note, size: 16, color: Colors.white),
                    const SizedBox(width: 4),
                    Flexible(
                      child: Text(
                        c.takeName,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontFamily: monoFont,
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                    ),
                    if (!c.isTakeActive) ...[
                      const SizedBox(width: 6),
                      const Icon(Icons.edit, size: 14, color: Colors.white70),
                    ],
                    if (c.droppedFrames > 0) ...[
                      const Spacer(),
                      Text(
                        'DROPOUTS',
                        style: monoLabel.copyWith(color: Colors.white),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Container(
            color: RecoColors.bg,
            padding: const EdgeInsets.all(8),
            child: Column(
              children: [
                SizedBox(
                  height: 40,
                  child: WaveformView(
                    peaks: c.meters.waveform,
                    repaint: c.meters,
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    const Text('MASTER', style: monoLabel),
                    const SizedBox(width: 8),
                    Expanded(
                      child: SizedBox(
                        height: 12,
                        child: SegmentMeter(
                          meters: c.meters,
                          axis: Axis.horizontal,
                          segments: 40,
                        ),
                      ),
                    ),
                  ],
                ),
                const Padding(
                  padding: EdgeInsets.only(left: 58, top: 3),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('-60', style: monoLabel),
                      Text('-48', style: monoLabel),
                      Text('-36', style: monoLabel),
                      Text('-24', style: monoLabel),
                      Text('-12', style: monoLabel),
                      Text('0', style: monoLabel),
                    ],
                  ),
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
    final label = widget.recording
        ? 'REC'
        : (widget.paused ? 'PAUSE' : 'READY');
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        border: Border.all(color: Colors.white, width: 2),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Steady while recording would hide a frozen app; blink like hardware does.
          FadeTransition(
            opacity: Tween(
              begin: 1.0,
              end: widget.recording || widget.paused ? 0.15 : 1.0,
            ).animate(_blink),
            child: Container(
              width: 10,
              height: 10,
              decoration: BoxDecoration(
                color: widget.recording || widget.paused
                    ? Colors.white
                    : Colors.transparent,
                border: Border.all(color: Colors.white, width: 2),
                shape: widget.paused ? BoxShape.rectangle : BoxShape.circle,
              ),
            ),
          ),
          const SizedBox(width: 6),
          Text(
            label,
            style: monoLabel.copyWith(color: Colors.white, fontSize: 13),
          ),
        ],
      ),
    );
  }
}

class _ChannelStrips extends StatelessWidget {
  const _ChannelStrips(this.controller);
  final RecorderController controller;

  static const _minStripWidth = 92.0;

  @override
  Widget build(BuildContext context) {
    final count = controller.channels.length;
    return LayoutBuilder(
      builder: (context, box) {
        // Few channels share the width; many channels scroll sideways.
        final width = (box.maxWidth / count).clamp(_minStripWidth, 220.0);
        return Center(
          child: ListView.builder(
            scrollDirection: Axis.horizontal,
            shrinkWrap: true,
            itemCount: count,
            itemBuilder: (context, i) =>
                SizedBox(width: width, child: _ChannelStripView(controller, i)),
          ),
        );
      },
    );
  }
}

class _ChannelStripView extends StatelessWidget {
  const _ChannelStripView(this.controller, this.index);
  final RecorderController controller;
  final int index;

  @override
  Widget build(BuildContext context) {
    final strip = controller.channels[index];
    final meters = controller.meters;
    final anySolo = controller.channels.any((c) => c.solo);
    final silent = strip.mute || (anySolo && !strip.solo);
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 3),
      padding: const EdgeInsets.fromLTRB(6, 8, 6, 6),
      decoration: BoxDecoration(
        color: RecoColors.panel,
        border: Border.all(
          color: strip.solo ? RecoColors.warm : RecoColors.line,
        ),
      ),
      child: Column(
        children: [
          Text(
            strip.name,
            style: monoLabel.copyWith(color: RecoColors.white, fontSize: 13),
          ),
          const SizedBox(height: 4),
          // Peak readout and clip lamp update at meter rate.
          ListenableBuilder(
            listenable: meters,
            builder: (context, _) {
              final hold = index < meters.holdDb.length
                  ? meters.holdDb[index]
                  : Meters.minDb;
              final clip = index < meters.clip.length && meters.clip[index];
              return Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(vertical: 2),
                color: clip ? RecoColors.red : RecoColors.bg,
                alignment: Alignment.center,
                child: Text(
                  clip
                      ? 'CLIP'
                      : (hold <= Meters.minDb
                            ? '-∞'
                            : '${hold.toStringAsFixed(0)} dB'),
                  style: monoLabel.copyWith(
                    color: clip ? Colors.white : RecoColors.grey,
                  ),
                ),
              );
            },
          ),
          const SizedBox(height: 6),
          Expanded(
            child: Row(
              children: [
                Expanded(
                  child: SegmentMeter(
                    meters: meters,
                    channel: index,
                    active: !silent,
                  ),
                ),
                SizedBox(
                  width: 40,
                  child: RotatedBox(
                    quarterTurns: 3,
                    child: Semantics(
                      label: 'Gain ${strip.name}',
                      child: Slider(
                        value: strip.gainDb,
                        min: -24,
                        max: 24,
                        divisions: 96,
                        onChanged: (v) => controller.setGainDb(index, v),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 4),
          GestureDetector(
            onDoubleTap: () => controller.setGainDb(index, 0),
            child: Text(
              '${strip.gainDb >= 0 ? '+' : ''}${strip.gainDb.toStringAsFixed(1)} dB',
              style: monoLabel,
            ),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: _ToggleKey(
                  label: 'M',
                  semantics: 'Mute ${strip.name}',
                  on: strip.mute,
                  onColor: RecoColors.red,
                  onTap: () => controller.toggleMute(index),
                ),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: _ToggleKey(
                  label: 'S',
                  semantics: 'Solo ${strip.name}',
                  on: strip.solo,
                  onColor: RecoColors.warm,
                  onTap: () => controller.toggleSolo(index),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ToggleKey extends StatelessWidget {
  const _ToggleKey({
    required this.label,
    required this.semantics,
    required this.on,
    required this.onColor,
    required this.onTap,
  });

  final String label;
  final String semantics;
  final bool on;
  final Color onColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    toggled: on,
    label: semantics,
    child: GestureDetector(
      onTap: onTap,
      child: Container(
        height: 44,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: on ? onColor : RecoColors.panelHi,
          border: Border.all(color: on ? onColor : RecoColors.line),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontFamily: monoFont,
            fontWeight: FontWeight.w900,
            fontSize: 16,
            color: on ? Colors.black : RecoColors.white,
          ),
        ),
      ),
    ),
  );
}

class _Transport extends StatelessWidget {
  const _Transport(this.controller);
  final RecorderController controller;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final ready = c.status == RecorderStatus.ready;
    return SizedBox(
      height: 92,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          _TransportKey(
            label: 'STOP',
            icon: Icons.stop,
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
            label: c.isPaused ? 'Resume recording' : 'Record',
            child: GestureDetector(
              onTap: !ready
                  ? null
                  : () {
                      if (c.isPaused) {
                        c.togglePause();
                      } else if (!c.isRecording) {
                        c.startRecording();
                      }
                    },
              child: Container(
                width: 84,
                height: 84,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: RecoColors.panel,
                  border: Border.all(
                    color: ready ? RecoColors.white : RecoColors.line,
                    width: 3,
                  ),
                ),
                alignment: Alignment.center,
                child: Container(
                  width: c.isRecording ? 60 : 52,
                  height: c.isRecording ? 60 : 52,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: ready ? RecoColors.red : RecoColors.line,
                  ),
                ),
              ),
            ),
          ),
          _TransportKey(
            label: c.isPaused ? 'RESUME' : 'PAUSE',
            icon: c.isPaused ? Icons.play_arrow : Icons.pause,
            enabled: c.isTakeActive,
            highlighted: c.isPaused,
            onTap: c.togglePause,
          ),
        ],
      ),
    );
  }
}

class _TransportKey extends StatelessWidget {
  const _TransportKey({
    required this.label,
    required this.icon,
    required this.enabled,
    required this.onTap,
    this.highlighted = false,
  });

  final String label;
  final IconData icon;
  final bool enabled;
  final bool highlighted;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = enabled ? RecoColors.white : RecoColors.line;
    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      child: GestureDetector(
        onTap: enabled ? onTap : null,
        child: Container(
          width: 84,
          height: 64,
          decoration: BoxDecoration(
            color: highlighted ? RecoColors.warm : RecoColors.panel,
            border: Border.all(
              color: highlighted ? RecoColors.warm : color,
              width: 2,
            ),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, color: highlighted ? Colors.black : color, size: 26),
              Text(
                label,
                style: monoLabel.copyWith(
                  color: highlighted ? Colors.black : color,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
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

/// Lays the record screen out to fill the viewport, but on very short
/// screens (small phones, split-screen) keeps a usable minimum height and
/// lets the whole screen scroll instead of squashing the meters.
class _FitOrScroll extends StatelessWidget {
  const _FitOrScroll({required this.child});
  final Widget child;

  static const _minHeight = 620.0;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) => box.maxHeight >= _minHeight
        ? child
        : SingleChildScrollView(
            child: SizedBox(height: _minHeight, child: child),
          ),
  );
}
