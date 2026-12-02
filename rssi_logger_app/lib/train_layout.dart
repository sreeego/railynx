// Train layout database -- physical coach dimensions and ordering for Indian
// Railways trains.
//
// DESIGN PRINCIPLES:
//   * All distance values are in METERS throughout this file.
//   * Coach lengths are measured over buffers (ICF) / over couplers (LHB),
//     which is the correct value for computing inter-coach walking distance.
//   * Door offsets are measured from the PLATFORM-SIDE of the coach end that
//     is closest to the Engine (forward end). Both doors are at the ends of
//     the coach body, so offset ~1.5 m from each end.
//   * Safety standoff distance: minimum safe lateral distance from coach body
//     while walking on the platform (used by the proximity warning).
//
// LIVE DATA: TrainLayoutDatabase.forTrain() first checks a static built-in
// map (covers the most common train configurations) and then can fall back to
// the eRail coach API. The async fetchAndCache() wrapper does this.
//
// RAKE TYPE INFERENCE (no API returns this directly):
//   * LHB coaches from NTES / eRail have an "L" prefix: LSLRD, LS1, LB1, LA1
//   * If ALL non-engine coaches have an "L" prefix  → LHB rake
//   * Otherwise                                      → ICF rake

import 'erail_service.dart';

enum RakeType { icf, lhb, memu, emu }

class DoorSpec {
  /// Distance from the FORWARD (engine-side) end of the coach body to the
  /// centre of this door, in meters.
  final double offsetFromForwardEnd;

  /// Clear opening width in meters.
  final double widthMeters;

  /// Clear opening height in meters.
  final double heightMeters;

  const DoorSpec({
    required this.offsetFromForwardEnd,
    required this.widthMeters,
    required this.heightMeters,
  });
}

class CoachSpec {
  /// Coach identifier as broadcast by the beacon, e.g. "S1", "B2", "A1".
  final String id;

  /// Display-friendly type label, e.g. "Sleeper", "AC 3-Tier", "General".
  final String typeName;

  /// Total length used for walking-distance calculations (over buffers / over
  /// couplers). This already accounts for the coupling geometry for ICF.
  final double lengthMeters;

  /// Gap between the END of this coach's body and the START of the next coach's
  /// body (LHB CBC gap ≈ 0.30 m; ICF screw-coupling gap is embedded inside
  /// lengthMeters and is effectively 0 additional gap for walk calculations).
  final double gapToNextMeters;

  /// Platform-side doors on this coach (usually 2 per side for ICF/LHB).
  final List<DoorSpec> doors;

  /// True when the beacon for this coach is assumed to be mounted near the
  /// FORWARD end door (closest to Engine). False = rear-end door (away from
  /// Engine). This affects which door offset we announce.
  final bool beaconAtForwardDoor;

  const CoachSpec({
    required this.id,
    required this.typeName,
    required this.lengthMeters,
    this.gapToNextMeters = 0.0,
    required this.doors,
    this.beaconAtForwardDoor = true,
  });

  /// The door at which the beacon is installed (used for "you're at the door"
  /// proximity guidance).
  DoorSpec get beaconDoor =>
      beaconAtForwardDoor ? doors.first : doors.last;
}

/// Full description of a train rake's physical layout.
class TrainLayout {
  /// Train number string (5 digits), e.g. "16792".
  final String trainNumber;

  /// Human-friendly name, e.g. "Palaruvi Express".
  final String trainName;

  final RakeType rakeType;

  /// Coaches IN ORDER from Engine end (index 0) to Tail/Guard end (last index).
  /// The first element is typically "ENG" or "SLR".
  final List<CoachSpec> coaches;

  /// Minimum safe lateral distance from the coach body (meters) while walking
  /// on the platform. Used for safety proximity warnings.
  final double safePlatformDistanceMeters;

  const TrainLayout({
    required this.trainNumber,
    required this.trainName,
    required this.rakeType,
    required this.coaches,
    this.safePlatformDistanceMeters = 1.0,
  });

  /// Returns the index of [coachId] in the ordered coach list, or -1.
  int indexOfCoach(String coachId) =>
      coaches.indexWhere((c) => c.id == coachId);

  /// Walking distance from [fromCoachId] to [toCoachId], in meters.
  /// Positive = walk toward Tail (away from Engine).
  /// Negative = walk toward Engine.
  /// Returns null if either coach is not in this layout.
  double? walkingDistance(String fromCoachId, String toCoachId) {
    final fromIdx = indexOfCoach(fromCoachId);
    final toIdx = indexOfCoach(toCoachId);
    if (fromIdx == -1 || toIdx == -1) return null;
    if (fromIdx == toIdx) return 0.0;

    double dist = 0.0;
    final step = fromIdx < toIdx ? 1 : -1;
    for (var i = fromIdx; i != toIdx; i += step) {
      dist += coaches[i].lengthMeters + coaches[i].gapToNextMeters;
    }
    return step == 1 ? dist : -dist;
  }

  /// Number of coaches the passenger must CROSS (not counting their current
  /// or target coach).
  int coachesBetween(String fromCoachId, String toCoachId) {
    final fromIdx = indexOfCoach(fromCoachId);
    final toIdx = indexOfCoach(toCoachId);
    if (fromIdx == -1 || toIdx == -1) return 0;
    return (toIdx - fromIdx).abs() - 1;
  }

  /// Direction description: "toward engine" or "toward tail".
  String direction(String fromCoachId, String toCoachId) {
    final fromIdx = indexOfCoach(fromCoachId);
    final toIdx = indexOfCoach(toCoachId);
    if (fromIdx == -1 || toIdx == -1) return 'unknown';
    if (toIdx < fromIdx) return 'toward engine';
    if (toIdx > fromIdx) return 'toward tail';
    return 'same coach';
  }
}

// ---------------------------------------------------------------------------
// STANDARD DOOR TEMPLATES
// ICF: 2 doors per side, each ~1.5 m from the coach ends.
//      Door clear width ~0.79 m (Sleeper/General), ~0.82 m (AC).
//      Door clear height ~1.97 m.
// LHB: 2 doors per side, each ~1.2 m from the coach ends.
//      Door clear width ~0.92 m. Height ~2.05 m.
// ---------------------------------------------------------------------------

const _icfSleeperDoors = [
  DoorSpec(offsetFromForwardEnd: 1.5, widthMeters: 0.79, heightMeters: 1.97),
  DoorSpec(offsetFromForwardEnd: 20.8, widthMeters: 0.79, heightMeters: 1.97),
];

const _icfAcDoors = [
  DoorSpec(offsetFromForwardEnd: 1.5, widthMeters: 0.82, heightMeters: 1.97),
  DoorSpec(offsetFromForwardEnd: 20.8, widthMeters: 0.82, heightMeters: 1.97),
];

const _lhbDoors = [
  DoorSpec(offsetFromForwardEnd: 1.2, widthMeters: 0.92, heightMeters: 2.05),
  DoorSpec(offsetFromForwardEnd: 22.8, widthMeters: 0.92, heightMeters: 2.05),
];

// ---------------------------------------------------------------------------
// COACH LENGTH CONSTANTS (meters, over buffers/couplers)
// ---------------------------------------------------------------------------
const double _icfLen = 22.297; // ICF over buffers
const double _lhbLen = 24.000; // LHB over couplers
const double _lhbGap = 0.30;   // LHB CBC inter-coach body gap (added separately)

// ---------------------------------------------------------------------------
// BUILT-IN TRAIN DATABASE
// ---------------------------------------------------------------------------

class TrainLayoutDatabase {
  TrainLayoutDatabase._();

  static const Map<String, TrainLayout> _builtIn = {
    // -------------------------------------------------------------------------
    // 16792 — PALARUVI EXPRESS (Punalur – Kollam/Thiruvananthapuram)
    // ICF rake. Typical composition (verify with station chart on travel day):
    //   ENG · SLR · GEN · GEN · S1 · S2 · S3 · S4 · S5 · S6 · S7 · B1 · SLR
    // Note: This is a GENERIC TEMPLATE for the typical ICF sleeper-class
    // formation. Actual rake on the travel day may differ.
    // -------------------------------------------------------------------------
    '16792': TrainLayout(
      trainNumber: '16792',
      trainName: 'Palaruvi Express',
      rakeType: RakeType.icf,
      coaches: [
        CoachSpec(id: 'ENG',  typeName: 'Engine',            lengthMeters: 18.0,    doors: []),
        CoachSpec(id: 'SLR',  typeName: 'Guard/Luggage (F)', lengthMeters: _icfLen, gapToNextMeters: 0, doors: _icfSleeperDoors),
        CoachSpec(id: 'GEN',  typeName: 'General (1)',        lengthMeters: _icfLen, doors: _icfSleeperDoors),
        CoachSpec(id: 'GEN2', typeName: 'General (2)',        lengthMeters: _icfLen, doors: _icfSleeperDoors),
        CoachSpec(id: 'S1',   typeName: 'Sleeper Class',      lengthMeters: _icfLen, doors: _icfSleeperDoors),
        CoachSpec(id: 'S2',   typeName: 'Sleeper Class',      lengthMeters: _icfLen, doors: _icfSleeperDoors),
        CoachSpec(id: 'S3',   typeName: 'Sleeper Class',      lengthMeters: _icfLen, doors: _icfSleeperDoors),
        CoachSpec(id: 'S4',   typeName: 'Sleeper Class',      lengthMeters: _icfLen, doors: _icfSleeperDoors),
        CoachSpec(id: 'S5',   typeName: 'Sleeper Class',      lengthMeters: _icfLen, doors: _icfSleeperDoors),
        CoachSpec(id: 'S6',   typeName: 'Sleeper Class',      lengthMeters: _icfLen, doors: _icfSleeperDoors),
        CoachSpec(id: 'S7',   typeName: 'Sleeper Class',      lengthMeters: _icfLen, doors: _icfSleeperDoors),
        CoachSpec(id: 'B1',   typeName: 'AC 3-Tier',          lengthMeters: _icfLen, doors: _icfAcDoors),
        CoachSpec(id: 'SLR2', typeName: 'Guard/Luggage (R)',  lengthMeters: _icfLen, doors: _icfSleeperDoors),
      ],
    ),

    // -------------------------------------------------------------------------
    // GENERIC ICF SLEEPER TEMPLATE — used as fallback for unknown ICF trains.
    // -------------------------------------------------------------------------
    '__icf_generic__': TrainLayout(
      trainNumber: '__icf_generic__',
      trainName: 'Generic ICF Train',
      rakeType: RakeType.icf,
      coaches: [
        CoachSpec(id: 'ENG',  typeName: 'Engine',       lengthMeters: 18.0,    doors: []),
        CoachSpec(id: 'SLR',  typeName: 'Guard (F)',     lengthMeters: _icfLen, doors: _icfSleeperDoors),
        CoachSpec(id: 'GEN',  typeName: 'General',       lengthMeters: _icfLen, doors: _icfSleeperDoors),
        CoachSpec(id: 'S1',   typeName: 'Sleeper',        lengthMeters: _icfLen, doors: _icfSleeperDoors),
        CoachSpec(id: 'S2',   typeName: 'Sleeper',        lengthMeters: _icfLen, doors: _icfSleeperDoors),
        CoachSpec(id: 'S3',   typeName: 'Sleeper',        lengthMeters: _icfLen, doors: _icfSleeperDoors),
        CoachSpec(id: 'S4',   typeName: 'Sleeper',        lengthMeters: _icfLen, doors: _icfSleeperDoors),
        CoachSpec(id: 'S5',   typeName: 'Sleeper',        lengthMeters: _icfLen, doors: _icfSleeperDoors),
        CoachSpec(id: 'S6',   typeName: 'Sleeper',        lengthMeters: _icfLen, doors: _icfSleeperDoors),
        CoachSpec(id: 'B1',   typeName: 'AC 3-Tier',      lengthMeters: _icfLen, doors: _icfAcDoors),
        CoachSpec(id: 'B2',   typeName: 'AC 3-Tier',      lengthMeters: _icfLen, doors: _icfAcDoors),
        CoachSpec(id: 'A1',   typeName: 'AC 2-Tier',      lengthMeters: _icfLen, doors: _icfAcDoors),
        CoachSpec(id: 'SLR2', typeName: 'Guard (R)',       lengthMeters: _icfLen, doors: _icfSleeperDoors),
      ],
    ),

    // -------------------------------------------------------------------------
    // GENERIC LHB TEMPLATE — used as fallback for unknown LHB trains.
    // -------------------------------------------------------------------------
    '__lhb_generic__': TrainLayout(
      trainNumber: '__lhb_generic__',
      trainName: 'Generic LHB Train',
      rakeType: RakeType.lhb,
      coaches: [
        CoachSpec(id: 'ENG',   typeName: 'Engine',       lengthMeters: 22.3,    gapToNextMeters: _lhbGap, doors: []),
        CoachSpec(id: 'LSLRD', typeName: 'Guard (F)',     lengthMeters: _lhbLen, gapToNextMeters: _lhbGap, doors: _lhbDoors),
        CoachSpec(id: 'LGS',   typeName: 'General',       lengthMeters: _lhbLen, gapToNextMeters: _lhbGap, doors: _lhbDoors),
        CoachSpec(id: 'LS1',   typeName: 'Sleeper',        lengthMeters: _lhbLen, gapToNextMeters: _lhbGap, doors: _lhbDoors),
        CoachSpec(id: 'LS2',   typeName: 'Sleeper',        lengthMeters: _lhbLen, gapToNextMeters: _lhbGap, doors: _lhbDoors),
        CoachSpec(id: 'LS3',   typeName: 'Sleeper',        lengthMeters: _lhbLen, gapToNextMeters: _lhbGap, doors: _lhbDoors),
        CoachSpec(id: 'LS4',   typeName: 'Sleeper',        lengthMeters: _lhbLen, gapToNextMeters: _lhbGap, doors: _lhbDoors),
        CoachSpec(id: 'LB1',   typeName: 'AC 3-Tier',      lengthMeters: _lhbLen, gapToNextMeters: _lhbGap, doors: _lhbDoors),
        CoachSpec(id: 'LB2',   typeName: 'AC 3-Tier',      lengthMeters: _lhbLen, gapToNextMeters: _lhbGap, doors: _lhbDoors),
        CoachSpec(id: 'LA1',   typeName: 'AC 2-Tier',      lengthMeters: _lhbLen, gapToNextMeters: _lhbGap, doors: _lhbDoors),
        CoachSpec(id: 'LH1',   typeName: 'AC 1st Class',   lengthMeters: _lhbLen, gapToNextMeters: _lhbGap, doors: _lhbDoors),
        CoachSpec(id: 'LSLR2', typeName: 'Guard (R)',       lengthMeters: _lhbLen, gapToNextMeters: 0.0,    doors: _lhbDoors),
      ],
    ),
  };

  /// Returns the built-in [TrainLayout] for [trainNumber], or null if unknown.
  static TrainLayout? builtIn(String trainNumber) => _builtIn[trainNumber];

  /// Builds a [TrainLayout] from an ordered list of coach IDs as returned by
  /// the eRail / indianrailapi coach-position API. Infers rake type from
  /// whether the first non-engine coach ID starts with "L".
  static TrainLayout fromCoachList({
    required String trainNumber,
    required String trainName,
    required List<String> orderedCoachIds,
  }) {
    // Infer rake type: LHB coaches start with "L" in NTES/eRail data.
    final lhbCount = orderedCoachIds
        .where((id) => id.startsWith('L') && id.length > 1)
        .length;
    final rakeType =
        lhbCount > orderedCoachIds.length / 2 ? RakeType.lhb : RakeType.icf;
    final isLhb = rakeType == RakeType.lhb;

    final coaches = orderedCoachIds.map((id) {
      final upper = id.toUpperCase();
      final isEngine = upper == 'ENG' || upper.startsWith('LOCO');
      final isGuard = upper.contains('SLR') || upper.contains('SLRD') || upper == 'GUARD';
      final isAc = upper.contains('A') || upper.contains('H') || upper == 'EC' || upper == 'CC';
      final isGeneral = upper == 'GEN' || upper == 'GS' || upper == 'LGS';

      final List<DoorSpec> doors;
      if (isEngine) {
        doors = [];
      } else if (isLhb) {
        doors = _lhbDoors;
      } else if (isAc) {
        doors = _icfAcDoors;
      } else {
        doors = _icfSleeperDoors;
      }

      final typeName = isEngine
          ? 'Engine'
          : isGuard
              ? 'Guard/Luggage'
              : isGeneral
                  ? 'General'
                  : isAc
                      ? 'AC Coach'
                      : 'Sleeper';

      return CoachSpec(
        id: id,
        typeName: typeName,
        lengthMeters: isEngine ? 22.3 : (isLhb ? _lhbLen : _icfLen),
        gapToNextMeters: isLhb ? _lhbGap : 0.0,
        doors: doors,
      );
    }).toList();

    return TrainLayout(
      trainNumber: trainNumber,
      trainName: trainName,
      rakeType: rakeType,
      coaches: coaches,
    );
  }

  /// Returns the best available layout for [trainNumber]:
  ///   1. Built-in exact match
  ///   2. Generic ICF template (as safe fallback)
  /// This synchronous version is used when offline or before the API call
  /// completes.
  static TrainLayout fallback(String trainNumber) =>
      _builtIn[trainNumber] ?? _builtIn['__icf_generic__']!;

  /// Asynchronously fetches live coach layout from eRail API.
  /// 1. If [trainNumber] has a built-in layout (e.g. 16792), returns that immediately.
  /// 2. Queries eRail API for ordered coach sequence.
  /// 3. If online response is received, constructs a custom [TrainLayout] via [fromCoachList].
  /// 4. If offline or call fails, falls back gracefully to [fallback(trainNumber)].
  static Future<TrainLayout> fetchAndCache({
    required String trainNumber,
    String? trainName,
  }) async {
    final cleanTrain = trainNumber.trim();
    final name = (trainName != null && trainName.trim().isNotEmpty)
        ? trainName.trim()
        : 'Train $cleanTrain';

    final builtin = _builtIn[cleanTrain];
    if (builtin != null) {
      return builtin;
    }

    final apiCoaches = await ErailService.fetchCoachComposition(cleanTrain);
    if (apiCoaches != null && apiCoaches.isNotEmpty) {
      return fromCoachList(
        trainNumber: cleanTrain,
        trainName: name,
        orderedCoachIds: apiCoaches,
      );
    }

    return fallback(cleanTrain);
  }
}
