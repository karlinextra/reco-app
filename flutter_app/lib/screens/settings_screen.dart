import 'package:flutter/material.dart';

import '../audio/audio_engine.dart';
import '../data/settings.dart';
import '../data/take_repository.dart';
import '../state/recorder_controller.dart';
import '../theme.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({
    super.key,
    required this.controller,
    required this.takes,
  });

  final RecorderController controller;
  final TakeRepository takes;

  @override
  Widget build(BuildContext context) {
    final settings = controller.settings;
    return SafeArea(
      child: ListenableBuilder(
        listenable: Listenable.merge([settings, controller]),
        builder: (context, _) {
          final locked = controller.isTakeActive;
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
            children: [
              const Text(
                'SETTINGS',
                style: TextStyle(
                  fontFamily: monoFont,
                  fontSize: 18,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 4,
                ),
              ),
              if (locked)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    'LOCKED WHILE RECORDING',
                    style: monoLabel.copyWith(color: RecoColors.warm),
                  ),
                ),
              _Section(
                title: 'SAMPLE RATE',
                hint: controller.sampleRate > 0
                    ? 'Input is running at ${AppSettings.sampleRateLabel(controller.sampleRate)}.'
                    : null,
                child: _Choices<int>(
                  values: AppSettings.sampleRates,
                  selected: settings.sampleRate,
                  label: AppSettings.sampleRateLabel,
                  onSelected: locked ? null : (v) => settings.sampleRate = v,
                ),
              ),
              _Section(
                title: 'BIT DEPTH',
                hint:
                    '24-bit is the safe default. 32-bit float cannot clip in the file.',
                child: _Choices<int>(
                  values: AppSettings.bitDepths,
                  selected: settings.bitDepth,
                  label: AppSettings.bitDepthLabel,
                  onSelected: locked ? null : (v) => settings.bitDepth = v,
                ),
              ),
              _Section(
                title: 'FILES PER TAKE',
                hint:
                    'Mono files are easier to mix in a DAW; a single file is easier to share.',
                child: _Choices<FileMode>(
                  values: FileMode.values,
                  selected: settings.fileMode,
                  label: (m) => m == FileMode.interleaved
                      ? 'Single WAV'
                      : 'Mono per channel',
                  onSelected: locked ? null : (v) => settings.fileMode = v,
                ),
              ),
              _Section(
                title: 'STORAGE',
                child: SelectableText(
                  takes.root.path,
                  style: const TextStyle(
                    fontFamily: monoFont,
                    fontSize: 12,
                    color: RecoColors.grey,
                  ),
                ),
              ),
              const _Section(
                title: 'ABOUT',
                child: Text(
                  'Reco — multichannel field recorder.',
                  style: TextStyle(color: RecoColors.grey),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.child, this.hint});
  final String title;
  final String? hint;
  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 24),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: monoLabel),
        const SizedBox(height: 8),
        child,
        if (hint != null) ...[
          const SizedBox(height: 6),
          Text(
            hint!,
            style: const TextStyle(fontSize: 12, color: RecoColors.grey),
          ),
        ],
      ],
    ),
  );
}

/// Row of mutually exclusive keys; [onSelected] null disables them.
class _Choices<T> extends StatelessWidget {
  const _Choices({
    required this.values,
    required this.selected,
    required this.label,
    required this.onSelected,
  });

  final List<T> values;
  final T selected;
  final String Function(T) label;
  final ValueChanged<T>? onSelected;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 6,
    runSpacing: 6,
    children: [
      for (final v in values)
        Semantics(
          button: true,
          selected: v == selected,
          child: GestureDetector(
            onTap: onSelected == null ? null : () => onSelected!(v),
            child: Container(
              height: 44,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              decoration: BoxDecoration(
                color: v == selected ? RecoColors.white : RecoColors.panel,
                border: Border.all(
                  color: v == selected ? RecoColors.white : RecoColors.line,
                ),
              ),
              // widthFactor keeps the key as wide as its label inside the Wrap.
              child: Center(
                widthFactor: 1,
                child: Text(
                  label(v).toUpperCase(),
                  style: monoLabel.copyWith(
                    fontSize: 12,
                    color: v == selected
                        ? Colors.black
                        : (onSelected == null
                              ? RecoColors.line
                              : RecoColors.white),
                  ),
                ),
              ),
            ),
          ),
        ),
    ],
  );
}
