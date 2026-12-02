// Haptic engine -- every event here pairs with a voice announcement
// elsewhere (voice_assistant.dart); haptic never carries safety-relevant
// information alone.
import 'package:vibration/vibration.dart';

enum HapticEvent {
  trainArriving,
  proximityPulse,
  arrivedAtCoach,
  lowConfidence,
  menuTick,
}

class HapticEngine {
  double intensityScale = 1.0; // 0.0-1.0, user-adjustable in settings
  bool _hasCustom = false;
  bool _checked = false;

  Future<void> _ensureChecked() async {
    if (_checked) return;
    _hasCustom = await Vibration.hasCustomVibrationsSupport();
    _checked = true;
  }

  Future<void> _vibrate(List<int> pattern, {List<int>? intensities}) async {
    await _ensureChecked();
    if (_hasCustom && intensities != null) {
      final scaled = intensities.map((v) => (v * intensityScale).round()).toList();
      await Vibration.vibrate(pattern: pattern, intensities: scaled);
    } else {
      await Vibration.vibrate(pattern: pattern);
    }
  }

  Future<void> fire(HapticEvent event, {double proximityFraction = 0.0}) async {
    switch (event) {
      case HapticEvent.trainArriving:
        await _vibrate([0, 120, 80, 120, 80, 120]);
        break;
      case HapticEvent.proximityPulse:
        final frac = proximityFraction.clamp(0.0, 1.0);
        final gap = (600 - (500 * frac)).round();
        final amp = (100 + (155 * frac)).round();
        await _vibrate([0, 80, gap], intensities: [0, amp, 0]);
        break;
      case HapticEvent.arrivedAtCoach:
        await _vibrate([0, 100, 60, 100, 60, 100]);
        break;
      case HapticEvent.lowConfidence:
        await _vibrate([0, 500]);
        break;
      case HapticEvent.menuTick:
        await _vibrate([0, 20]);
        break;
    }
  }

  Future<void> stop() async => Vibration.cancel();
}



