// Coach Navigator -- computes direction, distance, and door guidance from the
// passenger's currently detected coach (nearest beacon) to their booked coach.
//
// USAGE:
//   final nav = CoachNavigator(layout: myLayout, targetCoachId: 'S4');
//   final result = nav.navigate(currentCoachId: 'S1');
//   print(result.voiceSummary); // "Walk toward tail. Coach S4 is 3 coaches ahead."
//
// SAFETY:
//   proximityWarningActive is set when RSSI indicates the passenger is within
//   the unsafe lateral stand-off distance from the train (< 1 m from coach).
//   The detection_screen wires RSSI → isUnsafelyClose(), which sets the flag.

import 'train_layout.dart';

enum NavDirection {
  towardEngine,
  towardTail,
  sameCoach,
  unknown,
}

class NavigationResult {
  /// The coach the passenger is currently nearest to (from BLE).
  final String currentCoachId;

  /// The coach the passenger needs to reach (from ticket).
  final String targetCoachId;

  /// Direction to walk.
  final NavDirection direction;

  /// Total walking distance in meters (always positive).
  final double distanceMeters;

  /// Number of coaches to cross (not counting current or target).
  final int coachesBetween;

  /// Whether current coach == target coach.
  final bool isAtTargetCoach;

  /// Door width at the target coach's beacon door (meters).
  final double? targetDoorWidthMeters;

  /// Door height at the target coach's beacon door (meters).
  final double? targetDoorHeightMeters;

  /// Whether the passenger is dangerously close to the train side.
  final bool proximityWarningActive;

  const NavigationResult({
    required this.currentCoachId,
    required this.targetCoachId,
    required this.direction,
    required this.distanceMeters,
    required this.coachesBetween,
    required this.isAtTargetCoach,
    this.targetDoorWidthMeters,
    this.targetDoorHeightMeters,
    this.proximityWarningActive = false,
  });

  // ---------------------------------------------------------------------------
  // VOICE TEXT
  // ---------------------------------------------------------------------------

  /// Primary navigation sentence for TTS.
  String get voiceSummary {
    if (proximityWarningActive) {
      return 'Warning. You are very close to the train. Please step back one meter from the train.';
    }

    if (isAtTargetCoach) {
      final doorText = targetDoorWidthMeters != null
          ? ' Door width ${(targetDoorWidthMeters! * 100).round()} centimeters.'
          : '';
      return 'You have reached Coach $targetCoachId.$doorText The door is directly ahead of you.';
    }

    final dirText = direction == NavDirection.towardEngine
        ? 'toward the engine'
        : 'toward the tail of the train';
    final distText = distanceMeters >= 1.0
        ? '${distanceMeters.round()} meters'
        : 'less than one meter';
    final coachCountText = coachesBetween == 0
        ? 'It is the next coach.'
        : coachesBetween == 1
            ? 'You need to pass one coach.'
            : 'You need to pass $coachesBetween coaches.';

    return 'Walk $dirText. Your coach $targetCoachId is approximately $distText away. $coachCountText';
  }

  /// Short status line for the on-screen map.
  String get shortStatus {
    if (proximityWarningActive) return '⚠ Too close to train';
    if (isAtTargetCoach) return 'You are at Coach $targetCoachId';
    final arrow = direction == NavDirection.towardEngine ? '← ' : '→ ';
    return '$arrow${distanceMeters.round()} m to Coach $targetCoachId';
  }
}

class CoachNavigator {
  final TrainLayout layout;
  final String targetCoachId;

  // RSSI threshold (dBm) above which we treat the passenger as dangerously
  // close to the physical train body. Tuned conservatively: -45 dBm at 0.5 m
  // in a typical BLE environment.
  static const int _proximitySafetyThresholdDbm = -45;

  // RSSI threshold to declare "at target coach door" — stronger signal means
  // the passenger is within ~1–2 m of the beacon.
  static const int _atDoorThresholdDbm = -60;

  CoachNavigator({
    required this.layout,
    required this.targetCoachId,
  });

  /// Whether [rssiDbm] indicates the passenger is unsafely close to the train.
  bool isUnsafelyClose(int rssiDbm) => rssiDbm > _proximitySafetyThresholdDbm;

  /// Whether [rssiDbm] (of the TARGET coach beacon) indicates the passenger
  /// is at the door.
  bool isAtDoor(int rssiDbm) => rssiDbm > _atDoorThresholdDbm;

  /// Computes [NavigationResult] given the currently closest coach and the
  /// current RSSI of that coach's beacon.
  NavigationResult navigate({
    required String currentCoachId,
    required int currentRssiDbm,
  }) {
    final isAtTarget = currentCoachId == targetCoachId;
    final walkDist = layout.walkingDistance(currentCoachId, targetCoachId);
    final between = layout.coachesBetween(currentCoachId, targetCoachId);
    final dirStr = layout.direction(currentCoachId, targetCoachId);

    final NavDirection dir;
    switch (dirStr) {
      case 'toward engine':
        dir = NavDirection.towardEngine;
        break;
      case 'toward tail':
        dir = NavDirection.towardTail;
        break;
      case 'same coach':
        dir = NavDirection.sameCoach;
        break;
      default:
        dir = NavDirection.unknown;
    }

    final targetCoach = layout.coaches
        .where((c) => c.id == targetCoachId)
        .firstOrNull;
    final targetDoor = targetCoach?.beaconDoor;

    final unsafe = isUnsafelyClose(currentRssiDbm);

    return NavigationResult(
      currentCoachId: currentCoachId,
      targetCoachId: targetCoachId,
      direction: dir,
      distanceMeters: walkDist?.abs() ?? 0.0,
      coachesBetween: between,
      isAtTargetCoach: isAtTarget && isAtDoor(currentRssiDbm),
      targetDoorWidthMeters: targetDoor?.widthMeters,
      targetDoorHeightMeters: targetDoor?.heightMeters,
      proximityWarningActive: unsafe,
    );
  }
}
