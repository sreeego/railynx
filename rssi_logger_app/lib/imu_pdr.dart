import 'dart:async';
import 'dart:math';

import 'package:sensors_plus/sensors_plus.dart';

/// Smartphone IMU based Pedestrian Dead Reckoning.
///
/// Uses:
/// - accelerometer for adaptive step detection
/// - magnetometer + accelerometer for tilt-compensated heading
/// - Weinberg-style step-length estimation
///
/// The longitudinal direction is initialized from the first stable heading.
/// This is necessary because the phone itself does not know the physical
/// orientation of the railway track.
class PedestrianDeadReckoning {
  final double stepCoefficient;
  final Duration minimumStepInterval;

  StreamSubscription<AccelerometerEvent>? _accelerometerSub;
  StreamSubscription<MagnetometerEvent>? _magnetometerSub;

  final List<double> _verticalHistory = [];

  double? _lastStepTime;
  double? _lastHeading;
  double? _referenceHeading;

  double _minAcceleration = double.infinity;
  double _maxAcceleration = -double.infinity;

  double _ax = 0;
  double _ay = 0;
  double _az = 9.81;

  double _mx = 0;
  double _my = 0;
  double _mz = 0;

  bool _running = false;

  void Function(PdrStep step)? onStep;

  PedestrianDeadReckoning({
    this.stepCoefficient = 0.42,
    this.minimumStepInterval = const Duration(milliseconds: 300),
  });

  bool get isRunning => _running;

  double? get headingRadians => _lastHeading;

  double? get referenceHeadingRadians => _referenceHeading;

  Future<void> start() async {
    if (_running) return;

    _running = true;

    _accelerometerSub =
        accelerometerEventStream(
          samplingPeriod: const Duration(milliseconds: 50),
        ).listen(_onAccelerometer);

    _magnetometerSub =
        magnetometerEventStream(
          samplingPeriod: const Duration(milliseconds: 50),
        ).listen(_onMagnetometer);
  }

  Future<void> stop() async {
    _running = false;
    await _accelerometerSub?.cancel();
    await _magnetometerSub?.cancel();

    _accelerometerSub = null;
    _magnetometerSub = null;
  }

  void reset() {
    _verticalHistory.clear();
    _lastStepTime = null;
    _lastHeading = null;
    _referenceHeading = null;
    _minAcceleration = double.infinity;
    _maxAcceleration = -double.infinity;
  }

  void _onAccelerometer(AccelerometerEvent event) {
    _ax = event.x;
    _ay = event.y;
    _az = event.z;

    final magnitude =
        sqrt(event.x * event.x + event.y * event.y + event.z * event.z);

    // Remove the approximate gravity component.
    final dynamicAcceleration = magnitude - 9.81;

    _verticalHistory.add(dynamicAcceleration);

    if (_verticalHistory.length > 40) {
      _verticalHistory.removeAt(0);
    }

    _minAcceleration = min(_minAcceleration, dynamicAcceleration);
    _maxAcceleration = max(_maxAcceleration, dynamicAcceleration);

    if (_verticalHistory.length < 8) return;

    final mean =
        _verticalHistory.reduce((a, b) => a + b) /
        _verticalHistory.length;

    final variance =
        _verticalHistory
            .map((x) => (x - mean) * (x - mean))
            .reduce((a, b) => a + b) /
        _verticalHistory.length;

    final std = sqrt(max(variance, 0.0));

    // Adaptive threshold: quiet phone -> smaller threshold,
    // strong motion -> larger threshold.
    final threshold = max(0.55, min(1.8, 0.75 + std * 0.35));

    final current = _verticalHistory.last;

    if (current < threshold) return;

    // Require a local maximum.
    if (_verticalHistory.length >= 3) {
      final n = _verticalHistory.length;
      if (!(_verticalHistory[n - 2] <= _verticalHistory[n - 1] &&
          _verticalHistory[n - 1] >= _verticalHistory[n - 3])) {
        return;
      }
    }

    final now = DateTime.now();

    if (_lastStepTime != null &&
        now.difference(
              DateTime.fromMillisecondsSinceEpoch(
                _lastStepTime!.round(),
              ),
            ) <
            minimumStepInterval) {
      return;
    }

    _lastStepTime = now.millisecondsSinceEpoch.toDouble();

    final amplitude = max(
      0.1,
      _maxAcceleration - _minAcceleration,
    );

    // Weinberg-style model:
    // L = K * fourth_root(amax - amin)
    final double stepLength = (stepCoefficient * pow(amplitude, 0.25)).toDouble();

    final heading = _lastHeading ?? 0.0;

    _referenceHeading ??= heading;

    final relativeHeading = _wrapAngle(
      heading - _referenceHeading!,
    );

    // Project walking displacement onto the initialized railway axis.
    final longitudinalDisplacement =
        stepLength * cos(relativeHeading);

    onStep?.call(
      PdrStep(
        lengthMeters: stepLength,
        headingRadians: heading,
        longitudinalDisplacementMeters: longitudinalDisplacement,
        timestamp: now,
      ),
    );

    _minAcceleration = double.infinity;
    _maxAcceleration = -double.infinity;
  }

  void _onMagnetometer(MagnetometerEvent event) {
    _mx = event.x;
    _my = event.y;
    _mz = event.z;

    _updateHeading();
  }

  void _updateHeading() {
    final ax = _ax;
    final ay = _ay;
    final az = _az;

    final accelerationMagnitude = sqrt(
      ax * ax + ay * ay + az * az,
    );

    if (accelerationMagnitude < 1e-6) return;

    final nx = ax / accelerationMagnitude;
    final ny = ay / accelerationMagnitude;
    final nz = az / accelerationMagnitude;

    // Tilt compensation using accelerometer gravity direction.
    final roll = atan2(ny, nz);

    final pitch = atan2(
      -nx,
      sqrt(ny * ny + nz * nz),
    );

    final mxComp =
        _mx * cos(pitch) +
        _mz * sin(pitch);

    final myComp =
        _mx * sin(roll) * sin(pitch) +
        _my * cos(roll) -
        _mz * sin(roll) * cos(pitch);

    final heading = atan2(myComp, mxComp);

    _lastHeading = _wrapAngle(heading);
  }

  double _wrapAngle(double value) {
    var result = value;

    while (result > pi) {
      result -= 2 * pi;
    }

    while (result < -pi) {
      result += 2 * pi;
    }

    return result;
  }
}

class PdrStep {
  final double lengthMeters;
  final double headingRadians;
  final double longitudinalDisplacementMeters;
  final DateTime timestamp;

  const PdrStep({
    required this.lengthMeters,
    required this.headingRadians,
    required this.longitudinalDisplacementMeters,
    required this.timestamp,
  });
}

