// Live coach detection screen -- v4.
//
// NEW: Coach navigation + train map. Uses TrainLayout + CoachNavigator to
// guide visually impaired passengers from the currently detected coach beacon
// to their booked coach door, with safety proximity warnings.
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:permission_handler/permission_handler.dart';

import 'adaptive_filter.dart';
import 'bayesian_localizer.dart';
import 'hmm_smoothing.dart';
import 'imu_pdr.dart';
import 'particle_filter.dart';
import 'distance_model.dart';
import 'voice_assistant.dart';
import 'haptic_engine.dart';
import 'beacon_auth.dart';
import 'train_layout.dart';
import 'coach_navigator.dart';

enum SignalDisposition {
  verifiedAccepted,
  legacyAccepted,
  rejectedTrainMismatch,
  rejectedAuthFailure,
  rejectedForeignSignal,
}

class InspectedSignal {
  final String id;
  final String displayName;
  final String? coachId;
  final String? trainNumber;
  final int rssi;
  final SignalDisposition disposition;
  final String reason;
  final DateTime lastSeen;

  InspectedSignal({
    required this.id,
    required this.displayName,
    this.coachId,
    this.trainNumber,
    required this.rssi,
    required this.disposition,
    required this.reason,
    required this.lastSeen,
  });

  bool get isAccepted =>
      disposition == SignalDisposition.verifiedAccepted ||
      disposition == SignalDisposition.legacyAccepted;
}

class DetectionScreen extends StatefulWidget {
  final VoiceAssistant voice;
  final HapticEngine haptics;
  final String? confirmedTrainNumber; // from the scanned ticket, if any
  final String? confirmedCoachId;     // booked coach from the scanned ticket
  const DetectionScreen({
    super.key,
    required this.voice,
    required this.haptics,
    this.confirmedTrainNumber,
    this.confirmedCoachId,
  });

  @override
  State<DetectionScreen> createState() => _DetectionScreenState();
}

class _DetectionScreenState extends State<DetectionScreen> {
  static const Duration _livenessWindow = Duration(seconds: 5);

  final Map<String, AdaptiveRssiFilter> _filters = {};
  final BayesianCoachLocalizer _localizer = BayesianCoachLocalizer();
  final HmmSmoother _hmm = HmmSmoother();
  final PedestrianDeadReckoning _pdr = PedestrianDeadReckoning();
  final CoachParticleFilter _particleFilter = CoachParticleFilter();
  final DistanceModel _distanceModel = DistanceModel();

  bool _scanning = false;
  Timer? _rescanTimer;
  StreamSubscription<List<ScanResult>>? _scanSub;

  final Map<String, int> _latestRawRssi = {};
  final Map<String, double> _latestFilteredRssi = {};
  final Map<String, DateTime> _lastSeen = {};
  final List<Map<String, double>> _posteriorHistory = [];
  List<String> _hmmSequence = [];
  List<String> _lastCoachOrder = [];
  double _pendingPdrDisplacement = 0.0;
  bool _anyLiveSignal = false;
  String? _detectedTrainNumber;
  bool _trainMismatchAnnounced = false;
  DateTime _lastHapticPulse = DateTime.fromMillisecondsSinceEpoch(0);
  String? _lastHapticCoach;

  String? get _finalCoach {
    // When a live beacon is dominantly closer (> 60% Bayesian confidence),
    // immediately reflect physical reality without waiting for historical HMM lag.
    if (_localizer.confidence > 0.60 && _localizer.estimatedCoach != null) {
      return _localizer.estimatedCoach;
    }

    if (_hmmSequence.isNotEmpty) {
      return _hmmSequence.last;
    }

    return _particleFilter.estimatedCoach;
  }

  double get _finalConfidence {
    if (_localizer.confidence > 0.60) {
      return _localizer.confidence;
    }

    if (_hmmSequence.isNotEmpty) {
      return _hmm.lastConfidence;
    }

    return _particleFilter.confidence;
  }

  @override
  void initState() {
    super.initState();

    _distanceModel.load();
    _initNavigation();

    _pdr.onStep = (step) {
      _pendingPdrDisplacement +=
          step.longitudinalDisplacementMeters;
    };
  }

  @override
  void didUpdateWidget(DetectionScreen old) {
    super.didUpdateWidget(old);
    if (old.confirmedTrainNumber != widget.confirmedTrainNumber ||
        old.confirmedCoachId != widget.confirmedCoachId) {
      _initNavigation();
    }
  }

  @override
  void dispose() {
    _scanSub?.cancel();
    _rescanTimer?.cancel();
    _pdr.stop();
    super.dispose();
  }

  final BeaconAuth _beaconAuth = BeaconAuth(
    const String.fromEnvironment('BEACON_SECRET_KEY', defaultValue: 'CHANGE_ME_SHARED_SECRET'),
  );
  final Map<String, bool> _coachVerifiedStatus = {};
  final Map<String, String?> _beaconSecurityAlerts = {};

  // Security & Signal Inspection State
  final Map<String, InspectedSignal> _inspectedDevices = {};
  String _inspectionFilter = 'all'; // 'all', 'accepted', 'rejected'

  int get _acceptedSignalCount =>
      _inspectedDevices.values.where((s) => s.isAccepted).length;
  int get _rejectedSignalCount =>
      _inspectedDevices.values.where((s) => !s.isAccepted).length;

  // Navigation state
  TrainLayout? _trainLayout;
  CoachNavigator? _navigator;
  NavigationResult? _lastNavResult;

  void _initNavigation() {
    final trainNum = widget.confirmedTrainNumber;
    final coachId = widget.confirmedCoachId;
    if (trainNum == null || coachId == null) {
      _trainLayout = null;
      _navigator = null;
      _lastNavResult = null;
      return;
    }
    // 1. Instant fallback layout for zero-latency start
    _trainLayout = TrainLayoutDatabase.fallback(trainNum);
    _navigator = CoachNavigator(layout: _trainLayout!, targetCoachId: coachId);
    _lastNavResult = null;
    widget.voice.resetNavigationCache();

    // 2. Background live composition update from eRail API
    TrainLayoutDatabase.fetchAndCache(trainNumber: trainNum).then((liveLayout) {
      if (mounted && widget.confirmedTrainNumber == trainNum) {
        setState(() {
          _trainLayout = liveLayout;
          _navigator = CoachNavigator(layout: liveLayout, targetCoachId: coachId);
        });
      }
    }).catchError((_) {});
  }


  InspectedSignal _evaluateSignal(ScanResult r, DateTime now) {
    final mfg = r.advertisementData.manufacturerData;
    final name = r.advertisementData.advName.isNotEmpty
        ? r.advertisementData.advName
        : (r.device.platformName.isNotEmpty
            ? r.device.platformName
            : 'Unknown BLE Device');
    final deviceId = r.device.remoteId.str;
    final expectedTrain = widget.confirmedTrainNumber;

    if (mfg.containsKey(0xFFFF)) {
      final bytes = mfg[0xFFFF]!;
      // Authenticated packet: 12 bytes [TRAIN(5B)][COACH(1B)][COUNTER(2B)][HMAC(4B)]
      if (bytes.length == 12) {
        final authRes = _beaconAuth.verify(bytes);
        final coach = String.fromCharCode(bytes[5]);
        final trainId = authRes.trainId ??
            String.fromCharCodes(bytes.sublist(0, 5)).trim();

        if (!authRes.isValid) {
          return InspectedSignal(
            id: deviceId,
            displayName: name,
            coachId: coach,
            trainNumber: trainId,
            rssi: r.rssi,
            disposition: SignalDisposition.rejectedAuthFailure,
            reason: 'HMAC validation failed: ${authRes.reason}',
            lastSeen: now,
          );
        }

        if (expectedTrain != null &&
            expectedTrain.isNotEmpty &&
            trainId != expectedTrain) {
          return InspectedSignal(
            id: deviceId,
            displayName: name,
            coachId: coach,
            trainNumber: trainId,
            rssi: r.rssi,
            disposition: SignalDisposition.rejectedTrainMismatch,
            reason:
                'Train mismatch: Beacon is for Train $trainId (Ticket: $expectedTrain)',
            lastSeen: now,
          );
        }

        return InspectedSignal(
          id: deviceId,
          displayName: name,
          coachId: coach,
          trainNumber: trainId,
          rssi: r.rssi,
          disposition: SignalDisposition.verifiedAccepted,
          reason: 'Verified RailNav Beacon (HMAC-SHA256 valid)',
          lastSeen: now,
        );
      } else if (bytes.length >= 2) {
        // Legacy unauthenticated packet: [TRAIN][COACH]
        final rawStr = String.fromCharCodes(bytes).trim();
        String trainId;
        String coach;

        if (bytes.length >= 6 && RegExp(r'^\d{5}').hasMatch(rawStr)) {
          trainId = rawStr.substring(0, 5);
          coach = rawStr.substring(5).trim();
        } else {
          coach = String.fromCharCode(bytes.last);
          final trainBytes = bytes.sublist(0, bytes.length - 1);
          trainId = String.fromCharCodes(trainBytes).trim();
        }

        if (coach.isEmpty && name.startsWith('RN-') && name.length > 3) {
          coach = name.substring(3);
        }

        if (expectedTrain != null &&
            expectedTrain.isNotEmpty &&
            trainId.isNotEmpty &&
            trainId != expectedTrain) {
          return InspectedSignal(
            id: deviceId,
            displayName: name,
            coachId: coach,
            trainNumber: trainId,
            rssi: r.rssi,
            disposition: SignalDisposition.rejectedTrainMismatch,
            reason:
                'Train mismatch: Beacon is for Train $trainId (Ticket: $expectedTrain)',
            lastSeen: now,
          );
        }

        return InspectedSignal(
          id: deviceId,
          displayName: name,
          coachId: coach,
          trainNumber: trainId.isEmpty ? null : trainId,
          rssi: r.rssi,
          disposition: SignalDisposition.legacyAccepted,
          reason: 'Legacy Coach Beacon (Header 0xFFFF matched)',
          lastSeen: now,
        );
      }
    }

    // Name fallback for legacy mock beacons
    if (name.startsWith('RN-') && name.length > 3) {
      final coach = name.substring(3);
      return InspectedSignal(
        id: deviceId,
        displayName: name,
        coachId: coach,
        trainNumber: null,
        rssi: r.rssi,
        disposition: SignalDisposition.legacyAccepted,
        reason: 'Legacy Name-Only Beacon (RN-$coach)',
        lastSeen: now,
      );
    }

    // Foreign signal: Other mobile phones, earphones, smartwatches, non-train devices
    return InspectedSignal(
      id: deviceId,
      displayName: name,
      coachId: null,
      trainNumber: null,
      rssi: r.rssi,
      disposition: SignalDisposition.rejectedForeignSignal,
      reason: 'Foreign BLE signal: Missing RailNav train header (0xFFFF)',
      lastSeen: now,
    );
  }

  Future<void> _start() async {
    await [
      Permission.bluetoothScan,
      Permission.bluetoothConnect,
      Permission.locationWhenInUse,
    ].request();

    await widget.voice.init();

    _filters.clear();
    _latestRawRssi.clear();
    _latestFilteredRssi.clear();
    _lastSeen.clear();
    _posteriorHistory.clear();
    _coachVerifiedStatus.clear();
    _beaconSecurityAlerts.clear();
    _inspectedDevices.clear();

    _localizer.reset();
    _particleFilter.reset();
    _hmm.reset();

    _hmmSequence.clear();
    _lastCoachOrder.clear();

    _pendingPdrDisplacement = 0.0;

    _detectedTrainNumber = null;
    _trainMismatchAnnounced = false;

    await _pdr.stop();
    _pdr.reset();
    await _pdr.start();

    if (!mounted) return;

    setState(() {
      _scanning = true;
    });

    _scanSub = FlutterBluePlus.scanResults.listen((results) {
      final now = DateTime.now();

      for (final r in results) {
        final evaluated = _evaluateSignal(r, now);
        final deviceId = r.device.remoteId.str;
        final prev = _inspectedDevices[deviceId];

        _inspectedDevices[deviceId] = evaluated;

        if (evaluated.isAccepted) {
          final coachId = evaluated.coachId!;
          _coachVerifiedStatus[coachId] =
              (evaluated.disposition == SignalDisposition.verifiedAccepted);
          _beaconSecurityAlerts.remove(coachId);

          _latestRawRssi[coachId] = r.rssi;
          _lastSeen[coachId] = now;

          final filter = _filters.putIfAbsent(
            coachId,
            () => AdaptiveRssiFilter(),
          );
          _latestFilteredRssi[coachId] = filter.update(r.rssi.toDouble());

          if (evaluated.trainNumber != null) {
            _detectedTrainNumber = evaluated.trainNumber;
          }
        } else {
          // Reject foreign or untrusted signal: never feed into localization pipeline
          if (evaluated.coachId != null) {
            _beaconSecurityAlerts[evaluated.coachId!] = evaluated.reason;
          }

          if (prev == null || prev.disposition != evaluated.disposition) {
            debugPrint(
              '[SECURITY REJECT] Device: ${evaluated.displayName} ($deviceId) | Reason: ${evaluated.reason}',
            );
          }
        }
      }

      _runPipelineTick();
    });

    await FlutterBluePlus.startScan(
      continuousUpdates: true,
      continuousDivisor: 1,
      androidScanMode: AndroidScanMode.lowLatency,
      removeIfGone: const Duration(seconds: 4),
    );
  }
  Future<void> _stop() async {
    await FlutterBluePlus.stopScan();

    await _scanSub?.cancel();

    _scanSub = null;

    _rescanTimer?.cancel();

    await _pdr.stop();

    await widget.haptics.stop();

    if (mounted) {
      setState(() {
        _scanning = false;
      });
    }
  }
  bool get _trainMismatch =>
      widget.confirmedTrainNumber != null &&
      _detectedTrainNumber != null &&
      widget.confirmedTrainNumber != _detectedTrainNumber;

  void _runPipelineTick() {
    final now = DateTime.now();

    final liveCoaches = _lastSeen.entries
        .where(
          (e) =>
              now.difference(e.value) <
              _livenessWindow,
        )
        .map((e) => e.key)
        .toList();

    _anyLiveSignal = liveCoaches.isNotEmpty;

    if (!_anyLiveSignal) {
      widget.voice.announceState(
        hasSignal: false,
        confidence: 0.0,
      );

      if (mounted) {
        setState(() {});
      }

      return;
    }

    // --------------------------------------------------------
    // TRAIN MATCH CHECK
    // --------------------------------------------------------

    if (_trainMismatch &&
        !_trainMismatchAnnounced) {
      widget.voice.speakCustom(
        "Warning. This beacon is broadcasting train "
        "$_detectedTrainNumber, but your ticket is for "
        "train ${widget.confirmedTrainNumber}. "
        "This may not be your train.",
      );

      widget.haptics.fire(
        HapticEvent.lowConfidence,
      );

      _trainMismatchAnnounced = true;
    } else if (!_trainMismatch) {
      _trainMismatchAnnounced = false;
    }


    // --------------------------------------------------------
    // STAGE 1
    // ADAPTIVE RSSI FILTER
    // --------------------------------------------------------

    final filtered = <String, double>{};

    for (final coach in liveCoaches) {
      if (_latestFilteredRssi.containsKey(coach)) {
        filtered[coach] = _latestFilteredRssi[coach]!;
      } else if (_latestRawRssi.containsKey(coach)) {
        final filter = _filters.putIfAbsent(coach, () => AdaptiveRssiFilter());
        final value = filter.update(_latestRawRssi[coach]!.toDouble());
        filtered[coach] = value;
        _latestFilteredRssi[coach] = value;
      }
    }


    // --------------------------------------------------------
    // STAGE 2
    // BAYESIAN OBSERVATION MODEL
    // --------------------------------------------------------

    final bayesianPosterior =
        _localizer.update(filtered);


    // --------------------------------------------------------
    // STAGE 3
    // PEDESTRIAN DEAD RECKONING
    // --------------------------------------------------------

    final displacement =
        _pendingPdrDisplacement;

    _pendingPdrDisplacement = 0.0;


    // --------------------------------------------------------
    // STAGE 4
    // PARTICLE FILTER
    // --------------------------------------------------------

    _particleFilter.update(
      posterior: bayesianPosterior,
      displacementMeters: displacement,
    );

    final fusedPosterior =
        _particleFilter.coachPosterior;

    final coachOrder =
        _particleFilter.coachIds;


    // --------------------------------------------------------
    // RESET HMM IF THE STATE SPACE CHANGED
    // --------------------------------------------------------

    var orderChanged =
        coachOrder.length !=
        _lastCoachOrder.length;

    if (!orderChanged) {
      for (var i = 0;
          i < coachOrder.length;
          i++) {
        if (coachOrder[i] !=
            _lastCoachOrder[i]) {
          orderChanged = true;
          break;
        }
      }
    }

    if (orderChanged) {
      _posteriorHistory.clear();
      _hmmSequence.clear();
      _hmm.reset();

      _lastCoachOrder =
          List<String>.from(coachOrder);
    }


    // --------------------------------------------------------
    // HMM EMISSIONS
    // --------------------------------------------------------

    if (fusedPosterior.isNotEmpty) {
      _posteriorHistory.add(
        Map<String, double>.from(
          fusedPosterior,
        ),
      );

      if (_posteriorHistory.length > 12) {
        _posteriorHistory.removeAt(0);
      }
    }


    // --------------------------------------------------------
    // STAGE 5
    // HMM / VITERBI SMOOTHING
    // --------------------------------------------------------

    if (_posteriorHistory.isNotEmpty &&
        coachOrder.isNotEmpty) {
      _hmmSequence = _hmm.decode(
        _posteriorHistory,
        coachOrder,
      );
    }


    // --------------------------------------------------------
    // FINAL COACH
    // --------------------------------------------------------

    final estimated = _finalCoach;
    final confidence = _finalConfidence;


    // --------------------------------------------------------
    // DISTANCE ESTIMATION
    // --------------------------------------------------------

    final distance =
        estimated != null &&
                _latestFilteredRssi
                    .containsKey(estimated)
            ? _distanceModel.predictDistance(
                _latestFilteredRssi[estimated]!,
                _filters[estimated]!.variance,
              )
            : double.nan;


    // --------------------------------------------------------
    // NAVIGATION (coach → target door guidance)
    // --------------------------------------------------------

    if (estimated != null && _navigator != null && !_trainMismatch) {
      final currentRssi = _latestRawRssi[estimated] ?? -90;
      final navResult = _navigator!.navigate(
        currentCoachId: estimated,
        currentRssiDbm: currentRssi,
      );
      _lastNavResult = navResult;

      // Safety proximity warning takes highest priority.
      if (navResult.proximityWarningActive) {
        widget.haptics.fire(HapticEvent.lowConfidence);
        widget.voice.announceNavigation(navResult.voiceSummary);
      } else {
        widget.voice.announceNavigation(navResult.voiceSummary);
      }
    }


    // --------------------------------------------------------
    // VOICE (generic — only when no navigation target is set)
    // --------------------------------------------------------

    if (!_trainMismatch && _navigator == null) {
      widget.voice.announceState(
        hasSignal: true,
        estimatedCoach: estimated,
        confidence: confidence,
        distanceMeters: distance,
      );
    }


    // --------------------------------------------------------
    // HAPTICS (distance-paced rhythmic heartbeat pulse)
    // --------------------------------------------------------

    final nowTime = DateTime.now();

    // Subtle tactile notification when closest coach changes
    if (estimated != null && estimated != _lastHapticCoach) {
      widget.haptics.fire(HapticEvent.menuTick);
      _lastHapticCoach = estimated;
    }

    if (confidence < 0.45) {
      if (nowTime.difference(_lastHapticPulse).inMilliseconds >= 2500) {
        widget.haptics.fire(HapticEvent.lowConfidence);
        _lastHapticPulse = nowTime;
      }
    } else if (distance.isFinite) {
      // Pulse rhythm: 450ms when close (<2m), scaling up to 1600ms when far (~12m).
      final pulseIntervalMs = (450 + (distance.clamp(0.0, 15.0) * 80)).round();

      if (nowTime.difference(_lastHapticPulse).inMilliseconds >= pulseIntervalMs) {
        final fraction = (1.0 - (distance / 15.0)).clamp(0.0, 1.0);
        widget.haptics.fire(
          HapticEvent.proximityPulse,
          proximityFraction: fraction,
        );
        _lastHapticPulse = nowTime;
      }
    }

    if (mounted) {
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final estimated = _finalCoach;
    final confidence = _finalConfidence;
    final coachIds = _localizer.sortedCoachIds;

    final confidencePercent = (confidence * 100).clamp(0, 100).toStringAsFixed(0);
    final hasCoach = _scanning && _anyLiveSignal && estimated != null;

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 20,
        title: const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('RAILYNX'),
            SizedBox(height: 2),
            Text(
              'Coach detection',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: Color(0xFF8EA0AA),
              ),
            ),
          ],
        ),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
          children: [
            if (_trainMismatch && _scanning)
              Container(
                padding: const EdgeInsets.all(16),
                margin: const EdgeInsets.only(bottom: 16),
                decoration: BoxDecoration(
                  color: const Color(0xFF3A171C),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: const Color(0xFF6B2932)),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(
                      Icons.warning_amber_rounded,
                      color: Color(0xFFFF7B86),
                      size: 26,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        'Possible wrong train. Beacon $_detectedTrainNumber '
                        'does not match your ticket (${widget.confirmedTrainNumber}).',
                        style: const TextStyle(
                          fontSize: 14,
                          height: 1.4,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),

            // ---- NAVIGATION BANNER ----
            if (_lastNavResult != null && _scanning && !_trainMismatch) ...[
              _buildNavigationBanner(_lastNavResult!),
              const SizedBox(height: 14),
            ],

            // ---- TRAIN MAP ----
            if (_trainLayout != null && _scanning) ...[
              _buildTrainMap(_trainLayout!, estimated),
              const SizedBox(height: 14),
            ],

            Container(
              padding: const EdgeInsets.all(24),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    Color(0xFF17241F),
                    Color(0xFF101A18),
                  ],
                ),
                borderRadius: BorderRadius.circular(28),
                border: Border.all(color: const Color(0xFF24483B)),
              ),
              child: Column(
                children: [
                  Icon(
                    hasCoach
                        ? Icons.near_me_rounded
                        : Icons.radar_rounded,
                    size: 34,
                    color: const Color(0xFF45E0A3),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    hasCoach
                        ? 'NEAREST COACH'
                        : (_scanning ? 'SEARCHING' : 'READY'),
                    style: const TextStyle(
                      fontSize: 12,
                      letterSpacing: 1.5,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF91A79E),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    hasCoach ? 'Coach $estimated' : '-',
                    style: const TextStyle(
                      fontSize: 48,
                      height: 1,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -1.5,
                    ),
                  ),
                  if (hasCoach) ...[
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: (_coachVerifiedStatus[estimated] ?? false)
                            ? const Color(0xFF133827)
                            : const Color(0xFF3B2E14),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: (_coachVerifiedStatus[estimated] ?? false)
                              ? const Color(0xFF287954)
                              : const Color(0xFF7A5C1E),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            (_coachVerifiedStatus[estimated] ?? false)
                                ? Icons.verified_user_rounded
                                : Icons.shield_outlined,
                            size: 16,
                            color: (_coachVerifiedStatus[estimated] ?? false)
                                ? const Color(0xFF45E0A3)
                                : const Color(0xFFFFC107),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            (_coachVerifiedStatus[estimated] ?? false)
                                ? 'VERIFIED COACH (HMAC-SHA256)'
                                : 'UNVERIFIED BEACON (LEGACY MODE)',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.5,
                              color: (_coachVerifiedStatus[estimated] ?? false)
                                  ? const Color(0xFF45E0A3)
                                  : const Color(0xFFFFC107),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 14),
                  Text(
                    hasCoach
                        ? '$confidencePercent% confidence'
                        : (_scanning
                            ? 'Move near the railway coaches'
                            : 'Start detection when you are ready'),
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 15,
                      color: Color(0xFF9EADB5),
                    ),
                  ),
                  if (hasCoach) ...[
                    const SizedBox(height: 18),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(20),
                      child: LinearProgressIndicator(
                        value: confidence.clamp(0.0, 1.0),
                        minHeight: 8,
                      ),
                    ),
                  ],
                ],
              ),
            ),

            const SizedBox(height: 18),

            if (!_anyLiveSignal)
              Container(
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  color: const Color(0xFF111920),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: const Color(0xFF23313B)),
                ),
                child: Row(
                  children: [
                    Icon(
                      _scanning
                          ? Icons.bluetooth_searching_rounded
                          : Icons.info_outline_rounded,
                      color: const Color(0xFF7DE7FF),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        _scanning
                            ? 'Searching for nearby RAILYNX coach beacons...'
                            : 'Start detection to search for nearby coaches.',
                        style: const TextStyle(
                          color: Color(0xFFB4C0C6),
                          height: 1.35,
                        ),
                      ),
                    ),
                  ],
                ),
              )
            else
              ...coachIds.map((c) {
                final filt = _latestFilteredRssi[c];
                final post = _particleFilter.coachPosterior[c] ?? 0.0;
                final dist = filt != null
                    ? _distanceModel.predictDistance(
                        filt,
                        _filters[c]?.variance ?? 0.0,
                      )
                    : double.nan;

                return Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: c == estimated
                        ? const Color(0xFF14231E)
                        : const Color(0xFF111920),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: c == estimated
                          ? const Color(0xFF315E4D)
                          : const Color(0xFF23313B),
                    ),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 48,
                        height: 48,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: c == estimated
                              ? const Color(0xFF1D4A39)
                              : const Color(0xFF1B252C),
                          borderRadius: BorderRadius.circular(15),
                        ),
                        child: Text(
                          c,
                          style: const TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Text(
                                  c == estimated ? 'Closest coach' : 'Coach $c',
                                  style: const TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Icon(
                                  (_coachVerifiedStatus[c] ?? false)
                                      ? Icons.verified_user_rounded
                                      : Icons.shield_outlined,
                                  size: 14,
                                  color: (_coachVerifiedStatus[c] ?? false)
                                      ? const Color(0xFF45E0A3)
                                      : const Color(0xFFFFC107),
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(
                              dist.isFinite
                                  ? '${dist.toStringAsFixed(1)} m away'
                                  : 'Signal detected',
                              style: const TextStyle(
                                color: Color(0xFF8FA0AA),
                                fontSize: 13,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Text(
                        '${(post * 100).clamp(0, 100).toStringAsFixed(0)}%',
                        style: TextStyle(
                          color: c == estimated
                              ? const Color(0xFF45E0A3)
                              : const Color(0xFF9EADB5),
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ],
                  ),
                );
              }),

            _buildSecurityInspector(),

            const SizedBox(height: 8),

            FilledButton.icon(
              onPressed: _scanning ? _stop : _start,
              icon: Icon(
                _scanning
                    ? Icons.stop_rounded
                    : Icons.play_arrow_rounded,
              ),
              label: Text(
                _scanning ? 'Stop detection' : 'Start detection',
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // NAVIGATION BANNER
  // ---------------------------------------------------------------------------

  Widget _buildNavigationBanner(NavigationResult nav) {
    final isWarning = nav.proximityWarningActive;
    final isArrived = nav.isAtTargetCoach;

    final Color bgColor;
    final Color borderColor;
    final Color iconColor;
    final IconData icon;
    final String title;
    final String subtitle;

    if (isWarning) {
      bgColor = const Color(0xFF3A171C);
      borderColor = const Color(0xFF6B2932);
      iconColor = const Color(0xFFFF7B86);
      icon = Icons.warning_amber_rounded;
      title = 'Too Close to Train';
      subtitle = 'Please step back at least 1 meter from the train.';
    } else if (isArrived) {
      bgColor = const Color(0xFF0F2E22);
      borderColor = const Color(0xFF1D6644);
      iconColor = const Color(0xFF45E0A3);
      icon = Icons.door_sliding_rounded;
      title = 'You have reached Coach ${nav.targetCoachId}!';
      final doorW = nav.targetDoorWidthMeters;
      final doorH = nav.targetDoorHeightMeters;
      subtitle = doorW != null && doorH != null
          ? 'Door is ahead. Width ${(doorW * 100).round()} cm × Height ${(doorH * 100).round()} cm.'
          : 'The door is directly ahead of you.';
    } else {
      final dirIcon = nav.direction == NavDirection.towardEngine
          ? Icons.arrow_back_rounded
          : Icons.arrow_forward_rounded;
      bgColor = const Color(0xFF111C2C);
      borderColor = const Color(0xFF1E3A5F);
      iconColor = const Color(0xFF7DE7FF);
      icon = dirIcon;
      final dirText = nav.direction == NavDirection.towardEngine
          ? 'Toward Engine'
          : 'Toward Tail';
      title = '$dirText — ${nav.distanceMeters.round()} m';
      subtitle = nav.coachesBetween == 0
          ? 'Coach ${nav.targetCoachId} is the next coach.'
          : 'Pass ${nav.coachesBetween} coach${nav.coachesBetween == 1 ? '' : 'es'} to reach Coach ${nav.targetCoachId}.';
    }

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: borderColor),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: iconColor, size: 28),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: iconColor,
                    height: 1.3,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  subtitle,
                  style: const TextStyle(
                    fontSize: 13,
                    color: Color(0xFFB4C0C6),
                    height: 1.3,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // TRAIN MAP
  // ---------------------------------------------------------------------------

  Widget _buildTrainMap(TrainLayout layout, String? currentCoach) {
    final targetId = widget.confirmedCoachId;
    final coaches = layout.coaches;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 8),
          child: Row(
            children: [
              const Icon(
                Icons.train_rounded,
                size: 16,
                color: Color(0xFF45E0A3),
              ),
              const SizedBox(width: 6),
              Text(
                '${layout.trainName}  •  ${layout.rakeType.name.toUpperCase()} rake',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.5,
                  color: Color(0xFF8FA0AA),
                ),
              ),
            ],
          ),
        ),
        SizedBox(
          height: 82,
          child: ListView.builder(
            scrollDirection: Axis.horizontal,
            itemCount: coaches.length,
            itemBuilder: (context, i) {
              final coach = coaches[i];
              final isCurrent = coach.id == currentCoach;
              final isTarget = coach.id == targetId;
              final isEngine = coach.id == 'ENG' || coach.typeName == 'Engine';

              final Color bgColor;
              final Color borderColor;
              final Color labelColor;

              if (isCurrent && isTarget) {
                bgColor = const Color(0xFF133827);
                borderColor = const Color(0xFF45E0A3);
                labelColor = const Color(0xFF45E0A3);
              } else if (isCurrent) {
                bgColor = const Color(0xFF133827);
                borderColor = const Color(0xFF45E0A3);
                labelColor = const Color(0xFF45E0A3);
              } else if (isTarget) {
                bgColor = const Color(0xFF1C2B40);
                borderColor = const Color(0xFF7DE7FF);
                labelColor = const Color(0xFF7DE7FF);
              } else {
                bgColor = const Color(0xFF111920);
                borderColor = const Color(0xFF23313B);
                labelColor = const Color(0xFF6F828E);
              }

              return Padding(
                padding: const EdgeInsets.only(right: 6),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 400),
                      width: isEngine ? 36 : 54,
                      height: 52,
                      decoration: BoxDecoration(
                        color: bgColor,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: borderColor,
                          width: (isCurrent || isTarget) ? 2 : 1,
                        ),
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          if (isEngine)
                            Icon(
                              Icons.train_rounded,
                              size: 18,
                              color: labelColor,
                            )
                          else
                            Text(
                              coach.id,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: coach.id.length > 3 ? 9 : 11,
                                fontWeight: FontWeight.w800,
                                color: labelColor,
                              ),
                            ),
                          if (isCurrent && !isTarget)
                            const Text('📍', style: TextStyle(fontSize: 9)),
                          if (isTarget && !isCurrent)
                            const Text('🎯', style: TextStyle(fontSize: 9)),
                          if (isCurrent && isTarget)
                            const Text('✅', style: TextStyle(fontSize: 9)),
                        ],
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      isCurrent
                          ? 'HERE'
                          : isTarget
                              ? 'YOURS'
                              : '',
                      style: TextStyle(
                        fontSize: 8,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.5,
                        color: labelColor,
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 6),
        // Legend
        Row(
          children: [
            _buildMapLegendDot(const Color(0xFF45E0A3), 'You are here'),
            const SizedBox(width: 14),
            _buildMapLegendDot(const Color(0xFF7DE7FF), 'Your coach'),
          ],
        ),
      ],
    );
  }

  Widget _buildMapLegendDot(Color color, String label) {
    return Row(
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 5),
        Text(
          label,
          style: TextStyle(
            fontSize: 10,
            color: color.withAlpha(200),
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }

  Widget _buildSecurityInspector() {
    final allSignals = _inspectedDevices.values.toList()
      ..sort((a, b) => b.lastSeen.compareTo(a.lastSeen));

    final filteredSignals = allSignals.where((s) {
      if (_inspectionFilter == 'accepted') return s.isAccepted;
      if (_inspectionFilter == 'rejected') return !s.isAccepted;
      return true;
    }).toList();

    return Container(
      margin: const EdgeInsets.only(top: 14, bottom: 8),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFF10171D),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: const Color(0xFF1F2F3B)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.security_rounded,
                color: Color(0xFF45E0A3),
                size: 20,
              ),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'SIGNAL SECURITY & REJECTION INSPECTOR',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.8,
                    color: Color(0xFF9EADB5),
                  ),
                ),
              ),
              if (_inspectedDevices.isNotEmpty)
                GestureDetector(
                  onTap: () {
                    setState(() {
                      _inspectedDevices.clear();
                    });
                  },
                  child: const Text(
                    'Clear',
                    style: TextStyle(
                      fontSize: 12,
                      color: Color(0xFF7DE7FF),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
          // Counters row
          Row(
            children: [
              _buildStatBadge(
                label: 'Accepted',
                count: _acceptedSignalCount,
                color: const Color(0xFF45E0A3),
                bgColor: const Color(0xFF133827),
              ),
              const SizedBox(width: 8),
              _buildStatBadge(
                label: 'Rejected',
                count: _rejectedSignalCount,
                color: const Color(0xFFFF7B86),
                bgColor: const Color(0xFF38161B),
              ),
              const SizedBox(width: 8),
              _buildStatBadge(
                label: 'Total Scanned',
                count: _inspectedDevices.length,
                color: const Color(0xFF7DE7FF),
                bgColor: const Color(0xFF142B36),
              ),
            ],
          ),
          const SizedBox(height: 12),
          // Filter pills
          Row(
            children: [
              _buildFilterChip('all', 'All (${_inspectedDevices.length})'),
              const SizedBox(width: 6),
              _buildFilterChip('accepted', 'Accepted ($_acceptedSignalCount)'),
              const SizedBox(width: 6),
              _buildFilterChip('rejected', 'Rejected ($_rejectedSignalCount)'),
            ],
          ),
          const SizedBox(height: 10),
          // Signal List
          if (filteredSignals.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Center(
                child: Text(
                  _scanning
                      ? (_inspectionFilter == 'rejected'
                          ? 'No foreign signals detected yet.\n(Turn on phone/earbuds to test rejection)'
                          : 'Waiting for signals...')
                      : 'Start detection to inspect incoming Bluetooth signals.',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 12,
                    color: Color(0xFF6F828E),
                    height: 1.4,
                  ),
                ),
              ),
            )
          else
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 260),
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: filteredSignals.length,
                separatorBuilder: (_, __) => const SizedBox(height: 6),
                itemBuilder: (context, index) {
                  final s = filteredSignals[index];
                  final isAccepted = s.isAccepted;

                  final Color statusColor;
                  final IconData statusIcon;
                  final String badgeText;

                  switch (s.disposition) {
                    case SignalDisposition.verifiedAccepted:
                      statusColor = const Color(0xFF45E0A3);
                      statusIcon = Icons.verified_user_rounded;
                      badgeText = 'VERIFIED';
                      break;
                    case SignalDisposition.legacyAccepted:
                      statusColor = const Color(0xFF26C6DA);
                      statusIcon = Icons.check_circle_rounded;
                      badgeText = 'ACCEPTED';
                      break;
                    case SignalDisposition.rejectedTrainMismatch:
                      statusColor = const Color(0xFFFFB74D);
                      statusIcon = Icons.wrong_location_rounded;
                      badgeText = 'TRAIN MISMATCH';
                      break;
                    case SignalDisposition.rejectedAuthFailure:
                      statusColor = const Color(0xFFFF5252);
                      statusIcon = Icons.gpp_bad_rounded;
                      badgeText = 'AUTH FAILED';
                      break;
                    case SignalDisposition.rejectedForeignSignal:
                      statusColor = const Color(0xFFFF5252);
                      statusIcon = Icons.phonelink_erase_rounded;
                      badgeText = 'FOREIGN REJECTED';
                      break;
                  }

                  return Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    decoration: BoxDecoration(
                      color: const Color(0xFF141D24),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: statusColor.withAlpha(60),
                      ),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Icon(statusIcon, color: statusColor, size: 20),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      s.displayName,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w700,
                                        color: Colors.white,
                                      ),
                                    ),
                                  ),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: statusColor.withAlpha(40),
                                      borderRadius: BorderRadius.circular(6),
                                      border: Border.all(
                                        color: statusColor.withAlpha(90),
                                      ),
                                    ),
                                    child: Text(
                                      badgeText,
                                      style: TextStyle(
                                        fontSize: 9,
                                        fontWeight: FontWeight.w800,
                                        letterSpacing: 0.5,
                                        color: statusColor,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 3),
                              Text(
                                s.reason,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11,
                                  color: isAccepted
                                      ? const Color(0xFF91A79E)
                                      : const Color(0xFFB57D84),
                                  height: 1.2,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                'ID: ${s.id.length > 17 ? s.id.substring(s.id.length - 17) : s.id} • ${s.rssi} dBm',
                                style: const TextStyle(
                                  fontSize: 10,
                                  color: Color(0xFF6F828E),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildStatBadge({
    required String label,
    required int count,
    required Color color,
    required Color bgColor,
  }) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 8),
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: color.withAlpha(80)),
        ),
        child: Column(
          children: [
            Text(
              '$count',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w800,
                color: color,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              label,
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w600,
                color: color.withAlpha(200),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFilterChip(String filterKey, String label) {
    final selected = _inspectionFilter == filterKey;
    return GestureDetector(
      onTap: () {
        setState(() {
          _inspectionFilter = filterKey;
        });
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: selected ? const Color(0xFF223544) : const Color(0xFF131A21),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: selected ? const Color(0xFF45E0A3) : const Color(0xFF23313B),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected ? Colors.white : const Color(0xFF8FA0AA),
          ),
        ),
      ),
    );
  }
}



