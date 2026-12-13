import 'dart:async';

import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';
import 'package:share_plus/share_plus.dart';

import '../audio/sample_player.dart';
import '../data/take.dart';
import '../data/take_repository.dart';
import '../theme.dart';
import '../widgets/waveform.dart';
import 'process_screen.dart';
import 'record_screen.dart' show showNameDialog;

/// List of takes with preview playback, rename, share, save to Music and
/// delete.
class LibraryScreen extends StatefulWidget {
  const LibraryScreen({
    super.key,
    required this.takes,
    required this.player,
    this.saveToMusic,
  });

  final TakeRepository takes;
  final SamplePlayer player;

  /// Copies a take into the shared Music folder; returns what to tell the
  /// user. Null hides the action.
  final Future<String> Function(Take take)? saveToMusic;

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  final _player = AudioPlayer();
  StreamSubscription<PlayerState>? _stateSub;

  /// Take folder and file index currently loaded into the player.
  String? _loadedDir;
  int _loadedFile = 0;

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
    super.dispose();
  }

  Future<void> _togglePlay(Take take, [int file = 0]) async {
    try {
      if (_loadedDir == take.dir && _loadedFile == file) {
        _player.playing ? await _player.pause() : _player.play();
        return;
      }
      await _player.stop();
      await _player.setFilePath(take.filePaths[file]);
      setState(() {
        _loadedDir = take.dir;
        _loadedFile = file;
      });
      _player.play();
    } catch (e) {
      _toast('Cannot play this take: $e');
    }
  }

  Future<void> _seek(Take take, double fraction) async {
    if (_loadedDir != take.dir) return;
    await _player.seek(take.duration * fraction.clamp(0.0, 1.0));
  }

  Future<void> _edit(Take take) async {
    await _player.stop();
    if (!mounted) return;
    // The editor announces what it saved itself.
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => ProcessScreen(
          take: take,
          takes: widget.takes,
          player: widget.player,
        ),
      ),
    );
  }

  Future<void> _rename(Take take) async {
    final name = await showNameDialog(
      context,
      title: 'Rename take',
      initial: take.name,
    );
    if (name != null && name.trim().isNotEmpty) {
      await widget.takes.rename(take, name.trim());
    }
  }

  Future<void> _share(Take take) async {
    try {
      await SharePlus.instance.share(
        ShareParams(
          files: [
            for (final p in take.filePaths) XFile(p, mimeType: 'audio/wav'),
          ],
          subject: take.name,
        ),
      );
    } catch (e) {
      _toast('Cannot share: $e');
    }
  }

  Future<void> _saveToMusic(Take take) async {
    final message = await widget.saveToMusic!(take);
    _toast(message);
  }

  Future<void> _delete(Take take) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        shape: const RoundedRectangleBorder(),
        title: Text('Delete ${take.name}?'),
        content: const Text(
          'The audio files are removed from this device. This cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    if (_loadedDir == take.dir) {
      await _player.stop();
      _loadedDir = null;
    }
    await widget.takes.delete(take);
  }

  void _toast(String message) {
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: ListenableBuilder(
        listenable: widget.takes,
        builder: (context, _) {
          final takes = widget.takes.takes;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  RecoSpace.l,
                  RecoSpace.l,
                  RecoSpace.l,
                  RecoSpace.m,
                ),
                child: Row(
                  children: [
                    const Text('Library', style: RecoText.title),
                    const Spacer(),
                    Text(
                      takes.length == 1 ? '1 take' : '${takes.length} takes',
                      style: RecoText.label,
                    ),
                  ],
                ),
              ),
              Expanded(
                child: takes.isEmpty
                    ? const Center(
                        child: Text(
                          'No takes yet.\nRecord something on the Record tab.',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: RecoColors.grey),
                        ),
                      )
                    : RefreshIndicator(
                        onRefresh: widget.takes.refresh,
                        child: ListView.builder(
                          padding: const EdgeInsets.fromLTRB(
                            RecoSpace.l,
                            0,
                            RecoSpace.l,
                            RecoSpace.l,
                          ),
                          itemCount: takes.length,
                          itemBuilder: (context, i) {
                            final take = takes[i];
                            final loaded = _loadedDir == take.dir;
                            return _TakeCard(
                              take: take,
                              loaded: loaded,
                              loadedFile: loaded ? _loadedFile : 0,
                              playing: loaded && _player.playing,
                              positionStream: _player.positionStream,
                              onPlay: (file) => _togglePlay(take, file),
                              onSeek: (f) => _seek(take, f),
                              onEdit: () => _edit(take),
                              onRename: () => _rename(take),
                              onShare: () => _share(take),
                              onSaveToMusic: widget.saveToMusic == null
                                  ? null
                                  : () => _saveToMusic(take),
                              onDelete: () => _delete(take),
                            );
                          },
                        ),
                      ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _TakeCard extends StatelessWidget {
  const _TakeCard({
    required this.take,
    required this.loaded,
    required this.loadedFile,
    required this.playing,
    required this.positionStream,
    required this.onPlay,
    required this.onSeek,
    required this.onEdit,
    required this.onRename,
    required this.onShare,
    required this.onSaveToMusic,
    required this.onDelete,
  });

  final Take take;
  final bool loaded;
  final int loadedFile;
  final bool playing;
  final Stream<Duration> positionStream;
  final void Function(int file) onPlay;
  final ValueChanged<double> onSeek;
  final VoidCallback onEdit;
  final VoidCallback onRename;
  final VoidCallback onShare;
  final VoidCallback? onSaveToMusic;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final d = take.createdAt;
    String two(int n) => n.toString().padLeft(2, '0');
    final date =
        '${d.year}-${two(d.month)}-${two(d.day)} ${two(d.hour)}:${two(d.minute)}';
    final total = take.duration.inMilliseconds;

    return Container(
      margin: const EdgeInsets.only(bottom: RecoSpace.m),
      padding: const EdgeInsets.fromLTRB(
        RecoSpace.xs,
        RecoSpace.xs,
        0,
        RecoSpace.m,
      ),
      decoration: BoxDecoration(
        color: RecoColors.panel,
        border: Border.all(color: loaded ? RecoColors.red : RecoColors.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              IconButton(
                tooltip: playing ? 'Pause' : 'Play',
                iconSize: 32,
                color: RecoColors.white,
                icon: Icon(playing ? Icons.pause : Icons.play_arrow),
                onPressed: () => onPlay(loadedFile),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      take.name,
                      overflow: TextOverflow.ellipsis,
                      style: RecoText.name,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${formatDuration(take.duration)} · ${take.formatLabel}',

                      style: RecoText.value,
                    ),
                    Text(date, style: RecoText.value),
                  ],
                ),
              ),
              PopupMenuButton<VoidCallback>(
                icon: const Icon(Icons.more_vert, color: RecoColors.grey),

                onSelected: (action) => action(),
                itemBuilder: (context) => [
                  PopupMenuItem(value: onEdit, child: const Text('Edit')),
                  PopupMenuItem(value: onRename, child: const Text('Rename')),
                  PopupMenuItem(
                    value: onShare,
                    child: const Text('Share / export'),
                  ),
                  if (onSaveToMusic != null)
                    PopupMenuItem(
                      value: onSaveToMusic,
                      child: const Text('Save to Music'),
                    ),
                  PopupMenuItem(value: onDelete, child: const Text('Delete')),
                ],
              ),
            ],
          ),
          if (take.droppedFrames > 0 || take.interruptions.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(
                left: RecoSpace.m,
                bottom: RecoSpace.xs,
              ),
              child: Text(
                [
                  if (take.droppedFrames > 0) 'Dropouts during recording',
                  if (take.interruptions.isNotEmpty)
                    'Microphone taken ${take.interruptions.length == 1 ? 'once' : '${take.interruptions.length} times'}',
                ].join(' · '),
                style: RecoText.label.copyWith(color: RecoColors.warm),
              ),
            ),
          Padding(
            padding: const EdgeInsets.only(
              left: RecoSpace.m,
              right: RecoSpace.l,
            ),
            child: SizedBox(
              height: 44,
              child: LayoutBuilder(
                builder: (context, box) => GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapDown: (e) => onSeek(e.localPosition.dx / box.maxWidth),
                  onHorizontalDragUpdate: (e) =>
                      onSeek(e.localPosition.dx / box.maxWidth),
                  child: StreamBuilder<Duration>(
                    stream: loaded ? positionStream : null,
                    builder: (context, snapshot) => WaveformView(
                      peaks: take.peaks,
                      color: RecoColors.grey,
                      progress: loaded && total > 0
                          ? ((snapshot.data ?? Duration.zero).inMilliseconds /
                                    total)
                                .clamp(0.0, 1.0)
                          : null,
                    ),
                  ),
                ),
              ),
            ),
          ),
          // Split takes: one mono file per channel, pick which one to audition.
          if (take.files.length > 1)
            Padding(
              padding: const EdgeInsets.only(
                left: RecoSpace.m,
                top: RecoSpace.s,
              ),
              child: Wrap(
                spacing: 4,
                children: [
                  for (var i = 0; i < take.files.length; i++)
                    GestureDetector(
                      onTap: () => onPlay(i),
                      child: Container(
                        width: 44,
                        height: 32,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: loaded && loadedFile == i
                              ? RecoColors.red
                              : RecoColors.panelHi,
                          border: Border.all(color: RecoColors.line),
                        ),
                        child: Text(
                          '${i + 1}',
                          style: RecoText.value.copyWith(
                            color: RecoColors.white,
                          ),
                        ),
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
