import 'package:flutter/material.dart';

import 'data/take_repository.dart';
import 'screens/library_screen.dart';
import 'screens/record_screen.dart';
import 'screens/settings_screen.dart';
import 'state/recorder_controller.dart';
import 'theme.dart';

class RecoApp extends StatelessWidget {
  const RecoApp({super.key, required this.controller, required this.takes});

  final RecorderController controller;
  final TakeRepository takes;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Reco',
    debugShowCheckedModeBanner: false,
    theme: buildRecoTheme(),
    home: _Shell(controller: controller, takes: takes),
  );
}

class _Shell extends StatefulWidget {
  const _Shell({required this.controller, required this.takes});
  final RecorderController controller;
  final TakeRepository takes;

  @override
  State<_Shell> createState() => _ShellState();
}

class _ShellState extends State<_Shell> {
  int _tab = 0;

  static const _tabs = [
    (Icons.fiber_manual_record, 'RECORD'),
    (Icons.graphic_eq, 'LIBRARY'),
    (Icons.tune, 'SETTINGS'),
  ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      // IndexedStack keeps the record screen (and a running take) alive.
      body: IndexedStack(
        index: _tab,
        children: [
          RecordScreen(controller: widget.controller),
          LibraryScreen(takes: widget.takes),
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
                                style: monoLabel.copyWith(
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
