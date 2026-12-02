// Settings screen -- voice speed and haptic intensity configuration.
// Accessible and persisted locally.
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'voice_assistant.dart';
import 'haptic_engine.dart';

class SettingsScreen extends StatefulWidget {
  final VoiceAssistant voice;
  final HapticEngine haptics;
  const SettingsScreen({super.key, required this.voice, required this.haptics});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  double _speechRate = 0.5;
  double _hapticIntensity = 1.0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    setState(() {
      _speechRate = prefs.getDouble('speech_rate') ?? 0.5;
      _hapticIntensity = prefs.getDouble('haptic_intensity') ?? 1.0;
    });
    widget.voice.setSpeechRate(_speechRate);
    widget.haptics.intensityScale = _hapticIntensity;
  }

  Future<void> _saveSpeechRate(double v) async {
    setState(() => _speechRate = v);
    widget.voice.setSpeechRate(v);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble('speech_rate', v);
  }

  Future<void> _saveHapticIntensity(double v) async {
    setState(() => _hapticIntensity = v);
    widget.haptics.intensityScale = v;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble('haptic_intensity', v);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text('Voice speed', style: TextStyle(fontWeight: FontWeight.bold)),
          Slider(
            value: _speechRate, min: 0.1, max: 1.0, divisions: 9,
            label: _speechRate.toStringAsFixed(1),
            onChanged: _saveSpeechRate,
          ),
          const SizedBox(height: 24),
          const Text('Haptic intensity', style: TextStyle(fontWeight: FontWeight.bold)),
          Slider(
            value: _hapticIntensity, min: 0.0, max: 1.0, divisions: 10,
            label: _hapticIntensity.toStringAsFixed(1),
            onChanged: _saveHapticIntensity,
          ),
          const SizedBox(height: 24),
          ElevatedButton.icon(
            icon: const Icon(Icons.volume_up),
            label: const Text('Test voice'),
            onPressed: () => widget.voice.speakCustom(
                "This is RAILYNX speaking at the current voice speed."),
          ),
          const SizedBox(height: 8),
          ElevatedButton.icon(
            icon: const Icon(Icons.vibration),
            label: const Text('Test haptic'),
            onPressed: () => widget.haptics.fire(HapticEvent.arrivedAtCoach),
          ),
        ],
      ),
    );
  }
}
