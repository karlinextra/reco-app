import 'package:flutter/material.dart';

import 'audio/sample_player.dart';
import 'data/take_repository.dart';
import 'screens/library_screen.dart';
import 'screens/record_screen.dart';
import 'screens/settings_screen.dart';
import 'state/recorder_controller.dart';
import 'theme.dart';

class RecoApp extends StatelessWidget {
  const RecoApp({
    super.key,
    required this.controller,
    required this.takes,
    required this.player,
  });

  final RecorderController controller;
  final TakeRepository takes;
  final SamplePlayer player;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    // Rebuilds the theme when the font choice changes.
    listenable: controller.settings,
    builder: (context, _) => MaterialApp(
      title: 'Reco',
      debugShowCheckedModeBanner: false,
      theme: buildRecoTheme(controller.settings.font),
      home: _Shell(controller: controller, takes: takes, player: player),
    ),
  );
}

class _Shell extends StatefulWidget {
  const _Shell({
    required this.controller,
    required this.takes,
    required this.player,
  });
  final RecorderController controller;
  final TakeRepository takes;
  final SamplePlayer player;

  @override
  State<_Shell> createState() => _ShellState();
}

class _ShellState extends State<_Shell> {
  int _tab = 0;

  @override
  void initState() {
    super.initState();
    widget.controller.notice.addListener(_showNotice);
  }

  @override
  void dispose() {
    widget.controller.notice.removeListener(_showNotice);
    super.dispose();
  }

  /// Shows the controller's one-off messages on whichever tab is open: a take
  /// may stop on its own (full storage) while the user looks at the library.
  void _showNotice() {
    final message = widget.controller.notice.value;
    if (message == null || !mounted) return;
    widget.controller.notice.value = null;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  static const _tabs = [
    (Icons.fiber_manual_record, 'Record'),
    (Icons.graphic_eq, 'Library'),
    (Icons.tune, 'Settings'),
  ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      // IndexedStack keeps the record screen (and a running take) alive.
      body: IndexedStack(
        index: _tab,
        children: [
          RecordScreen(controller: widget.controller),
          LibraryScreen(
            takes: widget.takes,
            player: widget.player,
            saveToMusic: widget.controller.saveToMusic,
          ),
          SettingsScreen(controller: widget.controller, takes: widget.takes),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Container(
          height: 56,
          decoration: const BoxDecoration(
            border: Border(top: BorderSide(color: RecoColors.line)),
          ),
          child: Row(
            children: [
              for (var i = 0; i < _tabs.length; i++)
                Expanded(
                  child: Semantics(
                    button: true,
                    selected: _tab == i,
                    label: _tabs[i].$2,
                    child: InkWell(
                      onTap: () => setState(() => _tab = i),
                      child: Container(
                        color: _tab == i
                            ? RecoColors.panelHi
                            : Colors.transparent,
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              _tabs[i].$1,
                              size: 20,
                              color: _tab == i
                                  ? RecoColors.white
                                  : RecoColors.grey,
                            ),
                            const SizedBox(height: 2),
                            ExcludeSemantics(
                              child: Text(
                                _tabs[i].$2,
                                style: RecoText.label.copyWith(
                                  color: _tab == i
                                      ? RecoColors.white
                                      : RecoColors.grey,
                                ),
                              ),
                            ),
                          ],
                        ),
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
