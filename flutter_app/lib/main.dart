import 'package:flutter/material.dart';
import 'dart:async';
import 'dart:ffi';
import 'package:ffi/ffi.dart';
import 'native_audio.dart';
import 'dart:ui' as ui;
import 'package:flutter/services.dart';

import 'package:path_provider/path_provider.dart';
import 'dart:io';
import 'package:audio_waveforms/audio_waveforms.dart';

import 'package:permission_handler/permission_handler.dart';

// Request microphone permission before running the app
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final status = await Permission.microphone.request();

  // Explicitly initialize JUCE device manager on Android before any audio calls
  if (status.isGranted) {
    if (Platform.isAndroid) {
      final channel = MethodChannel('native_audio/device');
      try {
        await channel.invokeMethod('initJuceDeviceManager');
      } catch (e) {
        print('[ERROR] Failed to init JUCE device manager: $e');
      }
    }
    runApp(const CoreRecApp());
  } else {
    // Show a fallback UI with a button to open app settings
    runApp(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Text(
                  'Microphone permission is required to use this app.',
                  style: TextStyle(color: Colors.red, fontSize: 18),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 24),
                ElevatedButton(
                  onPressed: () {
                    openAppSettings();
                  },
                  child: const Text('Open App Settings'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class CoreRecApp extends StatelessWidget {
  const CoreRecApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'CoreRec',
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: const Color(0xFF0F1724),
        colorScheme: ColorScheme(
          brightness: Brightness.dark,
          primary: Color(0xFF0F1724), // black/graphite
          onPrimary: Colors.white,
          secondary: Color(0xFFFF4D4F), // red accent
          onSecondary: Colors.white,
          error: Color(0xFFFF4D4F),
          onError: Colors.white,
          background: Color(0xFF0F1724),
          onBackground: Colors.white,
          surface: Color(0xFF1A2332),
          onSurface: Colors.white,
        ),
        textTheme: const TextTheme(
          bodyLarge: TextStyle(color: Colors.white),
          bodyMedium: TextStyle(color: Colors.white),
          bodySmall: TextStyle(color: Colors.white),
          displayLarge: TextStyle(color: Colors.white),
          displayMedium: TextStyle(color: Colors.white),
          displaySmall: TextStyle(color: Colors.white),
          titleLarge: TextStyle(color: Colors.white),
          titleMedium: TextStyle(color: Colors.white),
          titleSmall: TextStyle(color: Colors.white),
        ),
        useMaterial3: true,
      ),
      home: const MainNavigation(),
    );
  }
}

class MainNavigation extends StatefulWidget {
  const MainNavigation({super.key});

  @override
  State<MainNavigation> createState() => _MainNavigationState();
}

class _MainNavigationState extends State<MainNavigation> {
  int _selectedIndex = 0;

  // Shared mock data for both screens
  final List<String> mockInputs = [
    'Built-in Mic',
    'USB Audio Interface',
    'External Mic',
  ];
  String selectedInput = 'Built-in Mic';
  final List<String> sampleRates = ['44.1 kHz', '48 kHz', '96 kHz'];
  String selectedSampleRate = '44.1 kHz';

  @override
  Widget build(BuildContext context) {
    final screens = [
      RecordScreen(
        mockInputs: mockInputs,
        selectedInput: selectedInput,
        onInputChanged: (input) {
          setState(() {
            selectedInput = input;
          });
        },
      ),
      LibraryScreen(),
      SettingsScreen(
        mockInputs: mockInputs,
        selectedInput: selectedInput,
        onInputChanged: (input) {
          setState(() {
            selectedInput = input;
          });
        },
        sampleRates: sampleRates,
        selectedSampleRate: selectedSampleRate,
        onSampleRateChanged: (rate) {
          setState(() {
            selectedSampleRate = rate;
          });
        },
      ),
    ];

    return Scaffold(
      body: screens[_selectedIndex],
      bottomNavigationBar: BottomNavigationBar(
        currentIndex: _selectedIndex,
        onTap: (index) {
          setState(() {
            _selectedIndex = index;
          });
        },
        items: const [
          BottomNavigationBarItem(icon: Icon(Icons.mic), label: 'Record'),
          BottomNavigationBarItem(
            icon: Icon(Icons.library_music),
            label: 'Library',
          ),
          BottomNavigationBarItem(
            icon: Icon(Icons.settings),
            label: 'Settings',
          ),
        ],
      ),
    );
  }
}

class RecordScreen extends StatefulWidget {
  final List<String> mockInputs;
  final String selectedInput;
  final ValueChanged<String> onInputChanged;

  const RecordScreen({
    super.key,
    required this.mockInputs,
    required this.selectedInput,
    required this.onInputChanged,
  });

  @override
  State<RecordScreen> createState() => _RecordScreenState();
}

class _RecordScreenState extends State<RecordScreen> {
  bool isRecording = false;
  bool isPaused = false;
  Timer? _levelTimer;
  Timer? _recordTimer;
  int recordSeconds = 0;

  int numChannels = 0;
  List<String> channelNames = [];
  List<double> channelLevels = [];
  List<bool> channelClipping = [];
  List<bool> channelMute = [];
  List<bool> channelSolo = [];
  List<double> channelGain = [];

  @override
  void initState() {
    super.initState();
    _refreshChannels();
  }

  Future<void> _refreshChannels() async {
    print('[DEBUG] Before NativeAudio.getNumInputChannels()');
    final n = await NativeAudio.getNumInputChannels();
    setState(() {
      numChannels = n;
      print('[DEBUG] After NativeAudio.getNumInputChannels(): $numChannels');
      channelNames = List.generate(
        numChannels,
        (i) => (NativeAudio.getInputChannelInfo(i).name as Pointer<Utf8>)
            .toDartString(),
      );
      channelLevels = List.filled(numChannels, 0.0);
      channelClipping = List.filled(numChannels, false);
      channelMute = List.generate(
        numChannels,
        (i) => NativeAudio.getInputChannelInfo(i).muted != 0,
      );
      channelSolo = List.generate(
        numChannels,
        (i) => NativeAudio.getInputChannelInfo(i).solo != 0,
      );
      channelGain = List.generate(
        numChannels,
        (i) => NativeAudio.getInputChannelInfo(i).gain,
      );
    });
    print('[DEBUG] Finished _refreshChannels()');
  }

  void _toggleRecording() {
    setState(() {
      if (!isRecording) {
        isRecording = true;
        isPaused = false;
        recordSeconds = 0;
        NativeAudio.startRecording();
        _startLevelPolling();
        _startRecordTimer();
      } else {
        isRecording = false;
        isPaused = false;
        NativeAudio.stopRecording();
        _stopLevelPolling();
        _stopRecordTimer();
        channelLevels = List.filled(numChannels, 0.0);
        channelClipping = List.filled(numChannels, false);
      }
    });
  }

  void _togglePause() {
    setState(() {
      if (isRecording && !isPaused) {
        isPaused = true;
        // TODO: NativeAudio.pauseRecording(); // stub, implement in FFI if needed
        _stopLevelPolling();
        _stopRecordTimer();
      } else if (isRecording && isPaused) {
        isPaused = false;
        // TODO: NativeAudio.resumeRecording(); // stub, implement in FFI if needed
        _startLevelPolling();
        _startRecordTimer();
      }
    });
  }

  void _startRecordTimer() {
    _recordTimer?.cancel();
    _recordTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      setState(() {
        recordSeconds += 1;
      });
    });
  }

  void _stopRecordTimer() {
    _recordTimer?.cancel();
    _recordTimer = null;
  }

  void _startLevelPolling() {
    _levelTimer?.cancel();
    _levelTimer = Timer.periodic(const Duration(milliseconds: 100), (_) async {
      final levels = await NativeAudio.getInputLevels();
      final clipping = await NativeAudio.getInputClipping();
      setState(() {
        channelLevels = List<double>.from(levels.map((l) => l.clamp(0.0, 1.0)));
        channelClipping = List<bool>.generate(
          clipping.length,
          (i) => clipping[i] != 0,
        );
      });
    });
  }

  void _stopLevelPolling() {
    _levelTimer?.cancel();
    _levelTimer = null;
  }

  @override
  void dispose() {
    _stopLevelPolling();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Record'), centerTitle: true),
      body: Padding(
        padding: const EdgeInsets.all(24.0),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            // MASTER BLOCK (red accent, white text)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 28),
              margin: const EdgeInsets.only(bottom: 32, top: 8),
              decoration: BoxDecoration(
                color: Color(0xFFFF4D4F),
                borderRadius: BorderRadius.circular(24),
                boxShadow: [
                  BoxShadow(
                    color: Colors.red.withOpacity(0.35),
                    blurRadius: 32,
                    spreadRadius: 4,
                    offset: Offset(0, 8),
                  ),
                ],
                border: Border.all(
                  color: Colors.white.withOpacity(0.18),
                  width: 2,
                  style: BorderStyle.solid,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Filename (editable, pixel/retro font)
                  Row(
                    children: [
                      Icon(Icons.music_note, color: Colors.white, size: 28),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextField(
                          controller: TextEditingController(
                            text: "recording.wav",
                          ),
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.bold,
                            fontSize: 22,
                            fontFamily: 'RobotoMono', // Pixel/retro accent
                            letterSpacing: 1.2,
                          ),
                          decoration: const InputDecoration(
                            border: InputBorder.none,
                            hintText: "Имя файла",
                            hintStyle: TextStyle(
                              color: Colors.white54,
                              fontFamily: 'RobotoMono',
                              letterSpacing: 1.2,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  // Timer and controls (pixel/retro font, larger buttons)
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        _formatDuration(Duration(seconds: recordSeconds)),
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                          fontSize: 32,
                          fontFamily: 'RobotoMono',
                          letterSpacing: 2.0,
                          shadows: [
                            Shadow(
                              color: Colors.black54,
                              blurRadius: 2,
                              offset: Offset(1, 1),
                            ),
                          ],
                        ),
                      ),
                      Row(
                        children: [
                          // Record/Stop (large, pixel border, glow)
                          GestureDetector(
                            onTap: _toggleRecording,
                            child: Container(
                              width: 64,
                              height: 64,
                              decoration: BoxDecoration(
                                color: isRecording
                                    ? Colors.white
                                    : Color(0xFFFF4D4F),
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: Colors.white,
                                  width: 3,
                                  style: BorderStyle.solid,
                                ),
                                boxShadow: [
                                  BoxShadow(
                                    color:
                                        (isRecording
                                                ? Colors.white
                                                : Colors.redAccent)
                                            .withOpacity(0.5),
                                    blurRadius: 16,
                                    spreadRadius: 2,
                                  ),
                                ],
                              ),
                              child: Icon(
                                isRecording
                                    ? Icons.stop
                                    : Icons.fiber_manual_record,
                                color: isRecording
                                    ? Color(0xFFFF4D4F)
                                    : Colors.white,
                                size: 40,
                              ),
                            ),
                          ),
                          const SizedBox(width: 20),
                          // Pause (large, pixel border)
                          if (isRecording)
                            GestureDetector(
                              onTap: _togglePause,
                              child: Container(
                                width: 48,
                                height: 48,
                                decoration: BoxDecoration(
                                  color: isPaused
                                      ? Color(0xFFFFB86B)
                                      : Colors.white24,
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: Colors.white,
                                    width: 2,
                                    style: BorderStyle.solid,
                                  ),
                                ),
                                child: Icon(
                                  isPaused ? Icons.play_arrow : Icons.pause,
                                  color: Colors.white,
                                  size: 28,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  // Master VU meter (retro/pixel style)
                  Row(
                    children: [
                      const Text(
                        "MASTER",
                        style: TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                          fontFamily: 'RobotoMono',
                          fontSize: 16,
                          letterSpacing: 1.5,
                        ),
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: Container(
                          height: 18,
                          decoration: BoxDecoration(
                            color: Colors.white12,
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(
                              color: Colors.white30,
                              width: 1.5,
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.white.withOpacity(0.08),
                                blurRadius: 4,
                                spreadRadius: 1,
                              ),
                            ],
                          ),
                          child: Stack(
                            children: [
                              FractionallySizedBox(
                                widthFactor: channelLevels.isNotEmpty
                                    ? channelLevels.reduce(
                                        (a, b) => a > b ? a : b,
                                      )
                                    : 0.0,
                                child: Container(
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    borderRadius: BorderRadius.circular(6),
                                    boxShadow: [
                                      BoxShadow(
                                        color: Colors.white.withOpacity(0.25),
                                        blurRadius: 6,
                                        spreadRadius: 1,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            // Divider for clear separation
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8.0),
              child: Divider(color: Colors.white24, thickness: 2, height: 2),
            ),
            Text('Channels', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 16),
            // Per-channel controls and VU meters
            ...List.generate(numChannels, (i) {
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 10.0),
                child: Container(
                  decoration: BoxDecoration(
                    color: Colors.white.withOpacity(0.03),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: channelSolo[i]
                          ? Color(0xFFFFB86B)
                          : (channelMute[i]
                                ? Colors.grey[700]!
                                : Color(0xFFFF4D4F)),
                      width: 2.5,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: channelSolo[i]
                            ? Color(0xFFFFB86B).withOpacity(0.18)
                            : Color(0xFFFF4D4F).withOpacity(0.10),
                        blurRadius: 8,
                        spreadRadius: 1,
                        offset: Offset(0, 2),
                      ),
                    ],
                  ),
                  padding: const EdgeInsets.symmetric(
                    vertical: 16,
                    horizontal: 18,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            Icons.adjust,
                            color: channelSolo[i]
                                ? Color(0xFFFFB86B)
                                : (channelMute[i]
                                      ? Colors.grey[700]
                                      : Colors.white),
                            size: 28,
                          ),
                          const SizedBox(width: 10),
                          Text(
                            channelNames.isNotEmpty
                                ? channelNames[i]
                                : 'Ch ${i + 1}',
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              color: Colors.white,
                              fontFamily: 'RobotoMono',
                              fontSize: 18,
                              letterSpacing: 1.1,
                            ),
                          ),
                          const SizedBox(width: 18),
                          // Mute
                          Semantics(
                            label: channelMute[i]
                                ? 'Unmute channel ${channelNames.isNotEmpty ? channelNames[i] : i + 1}'
                                : 'Mute channel ${channelNames.isNotEmpty ? channelNames[i] : i + 1}',
                            button: true,
                            child: Focus(
                              child: Tooltip(
                                message: channelMute[i] ? 'Unmute' : 'Mute',
                                child: GestureDetector(
                                  onTap: () {
                                    setState(() {
                                      channelMute[i] = !channelMute[i];
                                      NativeAudio.setChannelMute(
                                        i,
                                        channelMute[i] ? 1 : 0,
                                      );
                                    });
                                  },
                                  child: Container(
                                    width: 52,
                                    height: 52,
                                    decoration: BoxDecoration(
                                      color: channelMute[i]
                                          ? Colors.grey[800]
                                          : Color(0xFFFF4D4F),
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                        color: Colors.white,
                                        width: 2,
                                      ),
                                      boxShadow: [
                                        if (channelMute[i])
                                          BoxShadow(
                                            color: Colors.grey[700]!
                                                .withOpacity(0.2),
                                            blurRadius: 6,
                                          ),
                                      ],
                                    ),
                                    child: Icon(
                                      channelMute[i]
                                          ? Icons.volume_off
                                          : Icons.volume_up,
                                      color: Colors.white,
                                      size: 28,
                                    ),
                                  ),
                                ),
                              ),
                              onFocusChange: (hasFocus) {
                                // Optionally add visual focus highlight
                              },
                            ),
                          ),
                          const SizedBox(width: 12),
                          // Solo
                          Semantics(
                            label: channelSolo[i]
                                ? 'Disable solo for channel ${channelNames.isNotEmpty ? channelNames[i] : i + 1}'
                                : 'Solo channel ${channelNames.isNotEmpty ? channelNames[i] : i + 1}',
                            button: true,
                            child: Focus(
                              child: Tooltip(
                                message: channelSolo[i]
                                    ? 'Disable Solo'
                                    : 'Solo',
                                child: GestureDetector(
                                  onTap: () {
                                    setState(() {
                                      channelSolo[i] = !channelSolo[i];
                                      NativeAudio.setChannelSolo(
                                        i,
                                        channelSolo[i] ? 1 : 0,
                                      );
                                    });
                                  },
                                  child: Container(
                                    width: 52,
                                    height: 52,
                                    decoration: BoxDecoration(
                                      color: channelSolo[i]
                                          ? Color(0xFFFFB86B)
                                          : Colors.white24,
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                        color: Colors.white,
                                        width: 2,
                                      ),
                                      boxShadow: [
                                        if (channelSolo[i])
                                          BoxShadow(
                                            color: Color(
                                              0xFFFFB86B,
                                            ).withOpacity(0.2),
                                            blurRadius: 6,
                                          ),
                                      ],
                                    ),
                                    child: Icon(
                                      Icons.hearing,
                                      color: Colors.white,
                                      size: 28,
                                    ),
                                  ),
                                ),
                              ),
                              onFocusChange: (hasFocus) {
                                // Optionally add visual focus highlight
                              },
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          const SizedBox(width: 8),
                          // Gain label
                          Semantics(
                            label:
                                'Gain for channel ${channelNames.isNotEmpty ? channelNames[i] : i + 1}',
                            child: Text(
                              'Gain',
                              style: const TextStyle(
                                fontSize: 14,
                                color: Colors.white70,
                                fontFamily: 'RobotoMono',
                                letterSpacing: 1.0,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          // Gain slider
                          Expanded(
                            child: SliderTheme(
                              data: SliderTheme.of(context).copyWith(
                                activeTrackColor: Color(0xFFFF4D4F),
                                inactiveTrackColor: Colors.white24,
                                thumbColor: Colors.white,
                                overlayColor: Color(
                                  0xFFFF4D4F,
                                ).withOpacity(0.2),
                                trackHeight: 6,
                                thumbShape: const RoundSliderThumbShape(
                                  enabledThumbRadius: 10,
                                ),
                              ),
                              child: Slider(
                                value: channelGain[i],
                                min: -24.0,
                                max: 24.0,
                                divisions: 48,
                                label:
                                    '${channelGain[i].toStringAsFixed(1)} dB',
                                onChanged: (v) {
                                  setState(() {
                                    channelGain[i] = v;
                                    NativeAudio.setChannelGain(i, v);
                                  });
                                },
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      // VU meter
                      Row(
                        children: [
                          const SizedBox(width: 8),
                          Expanded(
                            child: Container(
                              height: 16,
                              decoration: BoxDecoration(
                                color: Colors.white12,
                                borderRadius: BorderRadius.circular(5),
                                border: Border.all(
                                  color: Colors.white30,
                                  width: 1.2,
                                ),
                                boxShadow: [
                                  BoxShadow(
                                    color: Colors.white.withOpacity(0.08),
                                    blurRadius: 2,
                                    spreadRadius: 1,
                                  ),
                                ],
                              ),
                              child: Stack(
                                children: [
                                  // Glow behind VU bar
                                  FractionallySizedBox(
                                    widthFactor: channelLevels.length > i
                                        ? channelLevels[i]
                                        : 0.0,
                                    child: Container(
                                      decoration: BoxDecoration(
                                        color:
                                            channelClipping.length > i &&
                                                channelClipping[i]
                                            ? Color(
                                                0xFFFF4D4F,
                                              ).withOpacity(0.25)
                                            : (isRecording
                                                  ? Color(
                                                      0xFFFF4D4F,
                                                    ).withOpacity(0.18)
                                                  : Color(
                                                      0xFFA8B3C0,
                                                    ).withOpacity(0.13)),
                                        borderRadius: BorderRadius.circular(5),
                                        boxShadow: [
                                          BoxShadow(
                                            color: Colors.white.withOpacity(
                                              0.22,
                                            ),
                                            blurRadius: 8,
                                            spreadRadius: 2,
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                  // Main VU bar
                                  FractionallySizedBox(
                                    widthFactor: channelLevels.length > i
                                        ? channelLevels[i]
                                        : 0.0,
                                    child: Container(
                                      decoration: BoxDecoration(
                                        color:
                                            channelClipping.length > i &&
                                                channelClipping[i]
                                            ? Color(0xFFFF4D4F)
                                            : (isRecording
                                                  ? Color(0xFFFF4D4F)
                                                  : Color(0xFFA8B3C0)),
                                        borderRadius: BorderRadius.circular(5),
                                        boxShadow: [
                                          BoxShadow(
                                            color: Colors.white.withOpacity(
                                              0.18,
                                            ),
                                            blurRadius: 4,
                                            spreadRadius: 1,
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          if (channelClipping.length > i && channelClipping[i])
                            Padding(
                              padding: const EdgeInsets.only(left: 8.0),
                              child: Icon(
                                Icons.warning,
                                color: Colors.red,
                                size: 22,
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              );
            }),
            const SizedBox(height: 24),
            // Mini waveform preview (stub: use VU levels as fake waveform)
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                'Waveform Preview (stub)',
                style: Theme.of(context).textTheme.titleSmall,
              ),
            ),
            SizedBox(
              height: 48,
              width: double.infinity,
              child: CustomPaint(
                painter: _WaveformPainter(channelLevels),
                size: ui.Size(double.infinity, 48),
              ),
            ),
            const SizedBox(height: 32),
            // Timer and controls
            if (isRecording)
              Text(
                _formatDuration(Duration(seconds: recordSeconds)),
                style: TextStyle(
                  color: isPaused ? Colors.orange : Colors.red,
                  fontWeight: FontWeight.bold,
                  fontSize: 24,
                ),
              ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                // Record/Stop button
                GestureDetector(
                  onTap: _toggleRecording,
                  child: Container(
                    width: 80,
                    height: 80,
                    decoration: BoxDecoration(
                      color: isRecording ? Colors.red : Colors.deepPurple,
                      shape: BoxShape.circle,
                      boxShadow: [
                        BoxShadow(
                          color: (isRecording ? Colors.red : Colors.deepPurple)
                              .withOpacity(0.3),
                          blurRadius: 16,
                          spreadRadius: 2,
                        ),
                      ],
                    ),
                    child: Icon(
                      isRecording ? Icons.stop : Icons.fiber_manual_record,
                      color: Colors.white,
                      size: 48,
                    ),
                  ),
                ),
                const SizedBox(width: 32),
                // Pause button
                if (isRecording)
                  GestureDetector(
                    onTap: _togglePause,
                    child: Container(
                      width: 60,
                      height: 60,
                      decoration: BoxDecoration(
                        color: isPaused ? Colors.orange : Colors.grey[400],
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        isPaused ? Icons.play_arrow : Icons.pause,
                        color: Colors.white,
                        size: 36,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            Text(
              isRecording
                  ? (isPaused ? 'Paused' : 'Recording...')
                  : 'Tap to Record',
              style: TextStyle(
                color: isRecording
                    ? (isPaused ? Color(0xFFFFB86B) : Color(0xFFFF4D4F))
                    : Color(0xFFA8B3C0),
                fontWeight: FontWeight.bold,
                fontSize: 18,
              ),
            ),
            const SizedBox(height: 40),
            // Input device list (placeholder)
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                'Input Device',
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            const SizedBox(height: 8),
            DropdownButton<String>(
              value: widget.selectedInput,
              items: widget.mockInputs
                  .map(
                    (input) =>
                        DropdownMenuItem(value: input, child: Text(input)),
                  )
                  .toList(),
              onChanged: (value) {
                if (value != null) {
                  widget.onInputChanged(value);
                  _refreshChannels();
                }
              },
            ),
          ],
        ),
      ),
    );
  }

  // Simple waveform painter using VU levels as stub data

  String _formatDuration(Duration d) {
    String twoDigits(int n) => n.toString().padLeft(2, '0');
    final m = twoDigits(d.inMinutes.remainder(60));
    final s = twoDigits(d.inSeconds.remainder(60));
    return '$m:$s';
  }
}

// --- Library/Process Sprint 2 Scaffold ---

class _StubWaveformPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, ui.Size size) {
    final paint = Paint()
      ..color = Color(0xFFFF4D4F)
      ..style = PaintingStyle.fill;
    // Draw a simple bar as a placeholder
    canvas.drawRect(
      Rect.fromLTWH(0, size.height / 3, size.width, size.height / 3),
      paint,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class Recording {
  final String filename;
  final Duration duration;
  final DateTime date;
  final String format;

  Recording({
    required this.filename,
    required this.duration,
    required this.date,
    required this.format,
  });
}

class LibraryScreen extends StatefulWidget {
  const LibraryScreen({super.key});

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  List<Recording> recordings = [];
  String? _sortBy = 'Date';
  String? _filterBy = 'All';

  List<Recording> _filteredAndSortedRecordings() {
    List<Recording> list = List.from(recordings);
    // Filter
    if (_filterBy != null && _filterBy != 'All') {
      list = list
          .where((r) => r.format.toUpperCase() == _filterBy!.toUpperCase())
          .toList();
    }
    // Sort
    switch (_sortBy) {
      case 'Name':
        list.sort((a, b) => a.filename.compareTo(b.filename));
        break;
      case 'Duration':
        list.sort((a, b) => b.duration.compareTo(a.duration));
        break;
      case 'Format':
        list.sort((a, b) => a.format.compareTo(b.format));
        break;
      case 'Date':
      default:
        list.sort((a, b) => b.date.compareTo(a.date));
    }
    return list;
  }

  @override
  void initState() {
    super.initState();
    _loadRecordings();
  }

  Future<void> _loadRecordings() async {
    // Scan the app's documents directory for audio files and extract metadata
    final List<Recording> found = [];
    try {
      final dir = await getApplicationDocumentsDirectory();
      final files = dir.listSync(recursive: false);
      for (final f in files) {
        if (f is File) {
          final ext = f.path.split('.').last.toLowerCase();
          if (['wav', 'flac', 'mp3', 'aac', 'm4a'].contains(ext)) {
            final stat = await f.stat();
            // Duration extraction would require a package; stub as 0:00 for now
            found.add(
              Recording(
                filename: f.uri.pathSegments.last,
                duration: Duration.zero,
                date: stat.modified,
                format: ext.toUpperCase(),
              ),
            );
          }
        }
      }
    } catch (e) {
      // Optionally handle error
    }
    setState(() {
      recordings = found;
    });
  }

  @override
  Widget build(BuildContext context) {
    // Sorting/filtering state
    final sortOptions = ['Date', 'Name', 'Duration', 'Format'];
    final filterFormats = ['All', 'WAV', 'FLAC', 'MP3', 'AAC', 'M4A'];
    String sortBy = _sortBy ?? 'Date';
    String filterBy = _filterBy ?? 'All';

    return Scaffold(
      appBar: AppBar(title: const Text('Library'), centerTitle: true),
      body: Padding(
        padding: const EdgeInsets.all(24.0),
        child: Column(
          children: [
            // Sorting and filtering controls
            Row(
              children: [
                const Text('Sort by:', style: TextStyle(color: Colors.white)),
                const SizedBox(width: 8),
                DropdownButton<String>(
                  value: sortBy,
                  dropdownColor: Color(0xFF1A2332),
                  items: sortOptions
                      .map(
                        (s) => DropdownMenuItem(
                          value: s,
                          child: Text(s, style: TextStyle(color: Colors.white)),
                        ),
                      )
                      .toList(),
                  onChanged: (val) {
                    if (val != null) setState(() => _sortBy = val);
                  },
                ),
                const SizedBox(width: 24),
                const Text('Format:', style: TextStyle(color: Colors.white)),
                const SizedBox(width: 8),
                DropdownButton<String>(
                  value: filterBy,
                  dropdownColor: Color(0xFF1A2332),
                  items: filterFormats
                      .map(
                        (f) => DropdownMenuItem(
                          value: f,
                          child: Text(f, style: TextStyle(color: Colors.white)),
                        ),
                      )
                      .toList(),
                  onChanged: (val) {
                    if (val != null) setState(() => _filterBy = val);
                  },
                ),
              ],
            ),
            const SizedBox(height: 16),
            Expanded(
              child: recordings.isEmpty
                  ? const Center(child: Text("No recordings found."))
                  : ListView.separated(
                      itemCount: _filteredAndSortedRecordings().length,
                      separatorBuilder: (_, __) =>
                          const Divider(height: 24, color: Colors.white24),
                      itemBuilder: (context, i) {
                        final rec = _filteredAndSortedRecordings()[i];
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            ListTile(
                              leading: Icon(
                                Icons.audiotrack,
                                color: Color(0xFFFF4D4F),
                              ),
                              title: Text(
                                rec.filename,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontFamily: 'RobotoMono',
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              subtitle: Text(
                                "${_formatDuration(rec.duration)} • ${rec.format} • ${_formatDate(rec.date)}",
                                style: const TextStyle(color: Colors.white70),
                              ),
                              trailing: PopupMenuButton<String>(
                                icon: Icon(
                                  Icons.more_vert,
                                  color: Colors.white54,
                                ),
                                onSelected: (value) async {
                                  if (value == 'delete') {
                                    final dir =
                                        await getApplicationDocumentsDirectory();
                                    final file = File(
                                      "${dir.path}/${rec.filename}",
                                    );
                                    if (await file.exists()) {
                                      await file.delete();
                                      setState(() {
                                        recordings.removeWhere(
                                          (r) => r.filename == rec.filename,
                                        );
                                      });
                                    }
                                  } else if (value == 'export') {
                                    // TODO: Implement real export (WAV/FLAC/AAC/MP3) logic
                                    showDialog(
                                      context: context,
                                      builder: (ctx) => AlertDialog(
                                        title: Text('Export'),
                                        content: Text(
                                          'Экспорт файла "${rec.filename}" (заглушка)',
                                        ),
                                        actions: [
                                          TextButton(
                                            onPressed: () =>
                                                Navigator.of(ctx).pop(),
                                            child: Text('OK'),
                                          ),
                                        ],
                                      ),
                                    );
                                  }
                                },
                                itemBuilder: (context) => [
                                  PopupMenuItem(
                                    value: 'export',
                                    child: Row(
                                      children: [
                                        Icon(
                                          Icons.upload_file,
                                          color: Colors.blueAccent,
                                        ),
                                        SizedBox(width: 8),
                                        Text('Экспорт'),
                                      ],
                                    ),
                                  ),
                                  PopupMenuItem(
                                    value: 'delete',
                                    child: Row(
                                      children: [
                                        Icon(
                                          Icons.delete,
                                          color: Colors.redAccent,
                                        ),
                                        SizedBox(width: 8),
                                        Text('Удалить'),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                              onTap: () {
                                // TODO: Open preview/process screen
                              },
                            ),
                            Padding(
                              padding: const EdgeInsets.only(
                                left: 16.0,
                                right: 16.0,
                                bottom: 8.0,
                              ),
                              child: FutureBuilder<Directory>(
                                future: getApplicationDocumentsDirectory(),
                                builder: (context, snapshot) {
                                  if (!snapshot.hasData) {
                                    return SizedBox(
                                      height: 36,
                                      child: Center(
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                        ),
                                      ),
                                    );
                                  }
                                  final filePath =
                                      "${snapshot.data!.path}/${rec.filename}";
                                  return SizedBox(
                                    height: 36,
                                    // TODO: Replace with real waveform widget when package is confirmed
                                    child: CustomPaint(
                                      size: ui.Size(double.infinity, 36),
                                      painter: _StubWaveformPainter(),
                                    ),
                                  );
                                },
                              ),
                            ),
                          ],
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }

  String _formatDuration(Duration d) {
    String twoDigits(int n) => n.toString().padLeft(2, '0');
    final m = twoDigits(d.inMinutes.remainder(60));
    final s = twoDigits(d.inSeconds.remainder(60));
    return '$m:$s';
  }

  String _formatDate(DateTime dt) {
    final now = DateTime.now();
    if (dt.year == now.year && dt.month == now.month && dt.day == now.day) {
      return "Today ${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}";
    }
    return "${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}";
  }
}

class SettingsScreen extends StatefulWidget {
  final List<String> mockInputs;
  final String selectedInput;
  final ValueChanged<String> onInputChanged;
  final List<String> sampleRates;
  final String selectedSampleRate;
  final ValueChanged<String> onSampleRateChanged;

  const SettingsScreen({
    super.key,
    required this.mockInputs,
    required this.selectedInput,
    required this.onInputChanged,
    required this.sampleRates,
    required this.selectedSampleRate,
    required this.onSampleRateChanged,
  });

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  List<String> deviceNames = [];
  int selectedDeviceIndex = 0;

  final List<String> bitDepths = ['16-bit', '24-bit', '32-bit float'];
  String selectedBitDepth = '24-bit';

  @override
  void initState() {
    super.initState();
    _refreshDevices();
  }

  Future<void> _refreshDevices() async {
    final n = await NativeAudio.getNumInputDevices();
    setState(() {
      deviceNames = List.generate(
        n,
        (i) => (NativeAudio.getInputDeviceInfo(i).name as Pointer<Utf8>)
            .toDartString(),
      );
      // Try to keep the selected device if possible
      if (deviceNames.isNotEmpty) {
        if (widget.selectedInput.isNotEmpty) {
          final idx = deviceNames.indexOf(widget.selectedInput);
          selectedDeviceIndex = idx >= 0 ? idx : 0;
        } else {
          selectedDeviceIndex = 0;
        }
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Settings'), centerTitle: true),
      body: Padding(
        padding: const EdgeInsets.all(24.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Input Device',
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                fontFamily: 'RobotoMono', // Pixel/retro accent
                color: Colors.white,
              ),
            ),
            const SizedBox(height: 8),
            Container(
              decoration: BoxDecoration(
                color: Colors.white12,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Colors.white24, width: 1.2),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: DropdownButton<String>(
                value: deviceNames.isNotEmpty
                    ? deviceNames[selectedDeviceIndex]
                    : null,
                items: deviceNames
                    .map(
                      (input) => DropdownMenuItem(
                        value: input,
                        child: Text(
                          input,
                          style: const TextStyle(
                            fontFamily: 'RobotoMono',
                            color: Colors.white,
                          ),
                        ),
                      ),
                    )
                    .toList(),
                onChanged: (value) {
                  if (value != null) {
                    final idx = deviceNames.indexOf(value);
                    if (idx >= 0) {
                      setState(() {
                        selectedDeviceIndex = idx;
                      });
                      NativeAudio.selectInputDevice(idx);
                      widget.onInputChanged(value);
                    }
                  }
                },
              ),
            ),
            const SizedBox(height: 32),
            Text(
              'Sample Rate',
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                fontFamily: 'RobotoMono',
                color: Colors.white,
              ),
            ),
            const SizedBox(height: 8),
            Container(
              decoration: BoxDecoration(
                color: Colors.white12,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Colors.white24, width: 1.2),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: DropdownButton<String>(
                value: widget.selectedSampleRate,
                items: widget.sampleRates
                    .map(
                      (rate) => DropdownMenuItem(
                        value: rate,
                        child: Text(
                          rate,
                          style: const TextStyle(
                            fontFamily: 'RobotoMono',
                            color: Colors.white,
                          ),
                        ),
                      ),
                    )
                    .toList(),
                onChanged: (value) {
                  if (value != null) {
                    widget.onSampleRateChanged(value);
                  }
                },
              ),
            ),
            const SizedBox(height: 32),
            Text(
              'Bit Depth',
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                fontFamily: 'RobotoMono',
                color: Colors.white,
              ),
            ),
            const SizedBox(height: 8),
            Container(
              decoration: BoxDecoration(
                color: Colors.white12,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Colors.white24, width: 1.2),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: DropdownButton<String>(
                value: selectedBitDepth,
                items: bitDepths
                    .map(
                      (depth) => DropdownMenuItem(
                        value: depth,
                        child: Text(
                          depth,
                          style: const TextStyle(
                            fontFamily: 'RobotoMono',
                            color: Colors.white,
                          ),
                        ),
                      ),
                    )
                    .toList(),
                onChanged: (value) {
                  if (value != null) {
                    setState(() {
                      selectedBitDepth = value;
                    });
                  }
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// Simple waveform painter using VU levels as stub data
class _PixelGridPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, ui.Size size) {
    final paint = Paint()
      ..color = Colors.white10
      ..strokeWidth = 1.0;
    const gridSize = 8.0;
    for (double x = 0; x < size.width; x += gridSize) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
    }
    for (double y = 0; y < size.height; y += gridSize) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _WaveformPainter extends CustomPainter {
  final List<double> levels;
  _WaveformPainter(this.levels);

  @override
  void paint(Canvas canvas, ui.Size size) {
    // Draw pixelated waveform as vertical bars
    final barWidth = 6.0;
    final n = levels.length;
    final paint = Paint()
      ..color = Color(0xFFFF4D4F)
      ..style = PaintingStyle.fill;
    final glowPaint = Paint()
      ..color = Color(0xFFFF4D4F).withOpacity(0.25)
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, 4);

    if (levels.isEmpty) return;
    for (int i = 0; i < n; ++i) {
      final x = size.width * i / n;
      final barHeight = (levels[i] * size.height).clamp(2.0, size.height);
      final y = size.height - barHeight;
      // Glow behind bar
      canvas.drawRect(
        Rect.fromLTWH(x, y - 2, barWidth, barHeight + 4),
        glowPaint,
      );
      // Main bar
      canvas.drawRect(Rect.fromLTWH(x, y, barWidth, barHeight), paint);
    }
  }

  @override
  bool shouldRepaint(covariant _WaveformPainter oldDelegate) =>
      oldDelegate.levels != levels;
}
