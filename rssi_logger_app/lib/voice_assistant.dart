// Continuous voice guidance. Announces on MEANINGFUL state changes only
// (coach estimate changed, confidence crossed a threshold, train
// appeared/disappeared) -- not every tick, which would be unusable noise
// for a blind user relying on this as their primary channel.
import 'package:flutter_tts/flutter_tts.dart';

class VoiceAssistant {
  final FlutterTts _tts = FlutterTts();
  String? _lastAnnouncedCoach;
  bool _lastLowConfidence = false;
  bool _lastHadSignal = false;
  DateTime _lastSpokenAt = DateTime.fromMillisecondsSinceEpoch(0);
  static const _minGapBetweenLines = Duration(seconds: 3);

  double speechRate = 0.5; // 0.0-1.0, user-adjustable in settings

  Future<void> init() async {
    await _tts.setSpeechRate(speechRate);
    await _tts.setVolume(1.0);
    await _tts.setPitch(1.0);
  }

  Future<void> setSpeechRate(double rate) async {
    speechRate = rate;
    await _tts.setSpeechRate(rate);
  }

  Future<void> _speak(String text) async {
    _lastSpokenAt = DateTime.now();
    await _tts.speak(text);
  }

  Future<void> repeatLast() async {
    // Re-speaks the most recent thing that would currently be true --
    // caller (main screen) should call announceState again with current
    // values on a "repeat" gesture instead of caching literal text, so it
    // never repeats stale info. This method exists as the hook point.
  }

  /// Call every tick with current pipeline state. Internally decides
  /// whether anything actually needs to be SAID this tick.
  Future<void> announceState({
    required bool hasSignal,
    String? estimatedCoach,
    required double confidence,
    double? distanceMeters,
  }) async {
    final now = DateTime.now();
    final tooSoon = now.difference(_lastSpokenAt) < _minGapBetweenLines;

    if (!hasSignal && _lastHadSignal) {
      await _speak("Signal lost. Searching for train.");
      _lastHadSignal = false;
      _lastAnnouncedCoach = null;
      return;
    }
    if (hasSignal && !_lastHadSignal) {
      await _speak("Train detected. Scanning for your coach.");
      _lastHadSignal = true;
      return;
    }
    if (!hasSignal) return; // nothing new to say while still searching

    final lowConfidence = confidence < 0.45;

    if (estimatedCoach != null && estimatedCoach != _lastAnnouncedCoach && !tooSoon) {
      final distText = distanceMeters != null && distanceMeters.isFinite
          ? ", about ${distanceMeters.toStringAsFixed(0)} meters away"
          : "";
      await _speak("Coach $estimatedCoach$distText.");
      _lastAnnouncedCoach = estimatedCoach;
      _lastLowConfidence = lowConfidence;
      return;
    }

    if (lowConfidence && !_lastLowConfidence && !tooSoon) {
      await _speak("Signal uncertain. Move slowly.");
      _lastLowConfidence = true;
      return;
    }
    if (!lowConfidence) {
      _lastLowConfidence = false;
    }
  }

  Future<void> announceArrival(String coach) async {
    await _speak("You have arrived at Coach $coach.");
  }

  String? _lastNavigationSummary;

  /// Call with the [voiceSummary] string from [NavigationResult].
  /// Speaks only when the summary changes meaningfully or when [forceRepeat]
  /// is true (e.g., user explicitly requests repeat).
  Future<void> announceNavigation(
    String voiceSummary, {
    bool forceRepeat = false,
  }) async {
    final now = DateTime.now();
    final tooSoon = now.difference(_lastSpokenAt) < _minGapBetweenLines;

    if (!forceRepeat && tooSoon) return;
    if (!forceRepeat && voiceSummary == _lastNavigationSummary) return;

    _lastNavigationSummary = voiceSummary;
    await _speak(voiceSummary);
  }

  /// Clears the cached navigation summary so the next call to
  /// [announceNavigation] will always speak (e.g., after coach changes).
  void resetNavigationCache() {
    _lastNavigationSummary = null;
  }

  Future<void> speakCustom(String text) async {
    await _speak(text);
  }
}

