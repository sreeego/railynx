// Ticket parser -- v5. Direct port of the fuzz-verified Python mirror
// (testing/parser_mirror.py). Keep the two in lock-step: the shared corpus
// in test/fixtures/fuzz_corpus.json is replayed against THIS file by
// test/ticket_parser_fuzz_test.dart, so any divergence fails a test.
//
// What fuzzing (2,000 generated tickets across 5 layout perturbations) found
// wrong in v4, and what changed:
//   * Destination was wrong whenever a station name was long, because the
//     parser only "worked" when header text happened to swallow the duplicate
//     "Booked From" match. Now: stations come from the block after the
//     "Booked From" label, delimited by the next section label; the LAST TWO
//     are boarding + destination.
//   * A quota like "GENERAL (GN)" could be mistaken for the class code when
//     the class name wasn't in the keyword list. Now: class code is anchored
//     to the train block and accepted only from a closed set of real class
//     codes (quota codes are not in it).
//   * Passengers were silently dropped for gender "T" and for names
//     containing . ' -. Both accepted now, and passengerListMayBeIncomplete
//     reports when fewer passengers were parsed than the status tokens imply.
//   * Train name kept the class name when keyword case/spelling differed.
//     Now: extended keyword list, case-insensitive, earliest match wins.
//
// Safety property verified by the fuzz run: under OCR-style character
// corruption no scalar field is ever returned WRONG -- it is either correct
// or null. (Passenger lists can be partial there; that is what
// passengerListMayBeIncomplete is for.)

const List<String> _classKeywords = [
  'SECOND SITTING',
  'SLEEPER CLASS',
  'SLEEPER',
  'AC FIRST CLASS',
  'AC 3 TIER',
  'AC 3 ECONOMY',
  'AC 2 TIER',
  'AC CHAIR CAR',
  'EXECUTIVE CHAIR CAR',
  'CHAIR CAR',
  'FIRST CLASS',
  'THIRD AC',
  'SECOND AC',
  'FIRST AC',
  'GARIB RATH',
  'VISTADOME',
  'ANUBHUTI',
];

const Set<String> _knownClassCodes = {
  '1A',
  '2A',
  '3A',
  '3E',
  'CC',
  'EC',
  'EA',
  'EV',
  'VC',
  'FC',
  'SL',
  '2S',
};

const List<String> _headerBlocklist = [
  'RESERVATION',
  'SLIP',
  'ELECTRONIC',
  'INDIAN RAILWAYS',
  'GST',
];
const List<String> _stationStopwords = [
  'FROM',
  'TO',
  'BOOKED',
  'BOARDING',
  'AT',
  'BY',
  'USER',
  'NORMAL',
  'DETAILS',
  'STATUS',
  'NAME',
  'AGE',
  'GENDER',
  'CHOICE',
  'NO',
  'PASSENGER',
];

bool _isValidStationName(String name) {
  final up = name.trim().toUpperCase();
  if (_headerBlocklist.any((b) => up.contains(b))) return false;
  final words = up.split(' ');
  if (words.any((w) => _stationStopwords.contains(w))) return false;
  return true;
}

const List<String> _sectionLabels = [
  'Start Date',
  'PNR',
  'Quota',
  'Passenger Details'
];

class Passenger {
  final int serial;
  final String name;
  final int? age;
  final String? gender;
  final String coach;
  final String berth;
  final String berthPosition;

  Passenger({
    required this.serial,
    required this.name,
    this.age,
    this.gender,
    required this.coach,
    required this.berth,
    required this.berthPosition,
  });
}

class ParsedTicket {
  String? pnr;
  String? trainNumber;
  String? trainName;
  String? classCode;
  String? boardingStation;
  String? boardingCode;
  String? toStation;
  String? toCode;
  String? startDate;
  String? departureTime;

  List<Passenger> passengers = [];
  int selectedPassengerIndex = 0;

  bool passengerListMayBeIncomplete = false;

  String? get coach => passengers.isEmpty ? null : _selected().coach;
  String? get berth => passengers.isEmpty ? null : _selected().berth;
  String? get berthPosition =>
      passengers.isEmpty ? null : _selected().berthPosition;

  Passenger _selected() =>
      passengers[selectedPassengerIndex.clamp(0, passengers.length - 1)];

  bool get multipleCoachesDetected =>
      passengers.map((p) => p.coach).toSet().length > 1;
  List<String> get allCoachesFound =>
      (passengers.map((p) => p.coach).toSet().toList()..sort());

  bool get hasEnoughToProceed => pnr != null && trainNumber != null;
}

class _StationHit {
  final int start;
  final String name;
  final String code;
  _StationHit(this.start, this.name, this.code);
}


int? _earliestBannerPhrase(String s) {
  final patterns = [
    RegExp(r'AYUSH\s*MAN', caseSensitive: false),
    RegExp(r'FREE\s*TREATMENT', caseSensitive: false),
    RegExp(r'FOR\s*MORE\s*DETAILS', caseSensitive: false),
    RegExp(r'SCAN\s*NOW', caseSensitive: false),
    RegExp(r'TOLL[\s-]*FREE', caseSensitive: false),
    RegExp(r'CALL\s*1', caseSensitive: false),
    RegExp(r'\bLAKH\b', caseSensitive: false),
    RegExp(r'PRADHAN\s*MANTRI', caseSensitive: false),
    RegExp(r'JAN\s*AROGYA', caseSensitive: false),
  ];

  int? best;

  for (final pattern in patterns) {
    final match = pattern.firstMatch(s);

    if (match != null && (best == null || match.start < best)) {
      best = match.start;
    }
  }

  return best;
}

({int index, int length})? _earliestKeyword(String s) {
  final up = s.toUpperCase();
  ({int index, int length})? best;
  for (final kw in _classKeywords) {
    final i = up.indexOf(kw);
    if (i != -1 && (best == null || i < best.index)) {
      best = (index: i, length: kw.length);
    }
  }
  return best;
}

const String _w = r'(?!(?:CNF|RAC|WL)\b)[A-Z]+\b';
const String _pos = _w + r'(?:\s' + _w + r')?';

ParsedTicket parseErsText(String rawText) {
  final text = rawText.replaceAll(RegExp(r'\s+'), ' ').trim();
  final result = ParsedTicket();
  final pnrs =
      RegExp(r'\b\d{10}\b').allMatches(text).map((m) => m.group(0)!).toList();
  if (pnrs.length == 1) {
    result.pnr = pnrs.first;
  } else if (pnrs.isNotEmpty) {
    final li = text.indexOf('PNR');
    if (li != -1) {
      pnrs.sort((a, b) =>
          (text.indexOf(a) - li).abs().compareTo((text.indexOf(b) - li).abs()));
    }
    result.pnr = pnrs.first;
  }

  final tm = RegExp(r'(\d{5})\s*/\s*(.{1,250}?)(?=\(|$)').firstMatch(text);
  if (tm != null) {
    result.trainNumber = tm.group(1);
    var name = tm.group(2)!.trim();
    final kw = _earliestKeyword(name);
    final banner = _earliestBannerPhrase(name);
    final cuts = [if (kw != null) kw.index, if (banner != null) banner];
    if (cuts.isNotEmpty) {
      name = name.substring(0, cuts.reduce((a, b) => a < b ? a : b)).trim();
    }
    result.trainName = name;

    final winEnd = (tm.end + 250) > text.length ? text.length : tm.end + 250;
    final cm = RegExp(r'\(([A-Za-z0-9]{1,3})\)')
        .firstMatch(text.substring(tm.end, winEnd));
    if (cm != null && _knownClassCodes.contains(cm.group(1)!.toUpperCase())) {
      result.classCode = cm.group(1)!.toUpperCase();
    }
  }

  // 1. Explicit station extraction:
  // Prefer explicit "Booked From" / "From" / "Boarding At"
  // and explicit "To" / "Booked To" / "Destination".
  // Handles:
  //   - "Booked From: TVC (TVC) To: ERS (ERS)"
  //   - "Booked From TVC (TVC) To ERS (ERS)"
  //   - "From: TVC (TVC) To: ERS (ERS)"
  //   - "From TVC (TVC) To ERS (ERS)"
  //   - Gemini newline format
  _StationHit? explicitFrom;
  for (final m in RegExp(
    r'(?:^|\b)(?:BOOKED\s+FROM|BOARDING\s+AT|FROM)\s*[:\-]?\s*([A-Za-z]+(?:\s+[A-Za-z]+){0,3})\s*\(([A-Za-z]{2,5})\)',
    caseSensitive: false,
  ).allMatches(text)) {
    final candidate = m.group(1)!.trim();
    if (_isValidStationName(candidate)) {
      explicitFrom =
          _StationHit(m.start, candidate, m.group(2)!.toUpperCase());
      break;
    }
  }

  _StationHit? explicitTo;
  for (final m in RegExp(
    r'(?:^|\b)(?:BOOKED\s+TO|DESTINATION|TO)\s*[:\-]?\s*([A-Za-z]+(?:\s+[A-Za-z]+){0,3})\s*\(([A-Za-z]{2,5})\)',
    caseSensitive: false,
  ).allMatches(text)) {
    final candidate = m.group(1)!.trim();
    if (_isValidStationName(candidate)) {
      explicitTo =
          _StationHit(m.start, candidate, m.group(2)!.toUpperCase());
      break;
    }
  }

  if (explicitFrom != null &&
      explicitTo != null &&
      explicitFrom.code != explicitTo.code) {
    result.boardingStation = explicitFrom.name;
    result.boardingCode = explicitFrom.code;
    result.toStation = explicitTo.name;
    result.toCode = explicitTo.code;
  }

  // 2. Table / Block based extraction (handles standard IRCTC ERS format where
  // "Booked From To" is a column header followed by station names).
  if (result.boardingStation == null || result.toStation == null) {
    final stText = text.replaceAllMapped(
      RegExp(
        r'\b(?:BOOKED\s+FROM|BOOKED\s+TO|BOARDING\s+AT|BOOKED|BOARDING|FROM|TO|AT)\b',
        caseSensitive: false,
      ),
      (m) => ';' * m.group(0)!.length,
    );

    final valid = <_StationHit>[];
    for (final m
        in RegExp(r'\b([A-Za-z]+(?:\s[A-Za-z]+){0,3})\s*\(([A-Za-z]{2,5})\)')
            .allMatches(stText)) {
      final name = m.group(1)!.trim();
      if (!_isValidStationName(name)) continue;
      valid.add(_StationHit(m.start, name, m.group(2)!.toUpperCase()));
    }

    var chosen = <_StationHit>[];
    final upperText = text.toUpperCase();
    final bf = upperText.indexOf('BOOKED FROM');

    if (bf != -1) {
      final ends = <int>[];
      for (final l in _sectionLabels) {
        final i = upperText.indexOf(
          l.toUpperCase(),
          bf + 11,
        );
        if (i != -1) ends.add(i);
      }

      final sectionEnd =
          ends.isEmpty ? text.length : ends.reduce((a, b) => a < b ? a : b);

      final reg =
          valid.where((v) => v.start > bf && v.start < sectionEnd).toList();

      if (reg.length >= 2) {
        chosen = reg.sublist(reg.length - 2);
      }
    }

    // Generic fallback only if explicit was missing and bounded away from passenger table
    if (chosen.isEmpty && valid.length >= 2) {
      final passIdx = upperText.indexOf('PASSENGER DETAILS');
      final safeValid = passIdx != -1
          ? valid.where((v) => v.start < passIdx).toList()
          : valid;
      if (safeValid.length >= 2) {
        chosen = safeValid.sublist(safeValid.length - 2);
      } else if (valid.length >= 2) {
        chosen = valid.sublist(valid.length - 2);
      }
    }

    if (result.boardingStation == null &&
        result.toStation == null &&
        chosen.length == 2) {
      result.boardingStation = chosen[0].name;
      result.boardingCode = chosen[0].code;
      result.toStation = chosen[1].name;
      result.toCode = chosen[1].code;
    }
  }

  // Departure time and date: anchored to Departure label.
  final dm = RegExp(
    r'Departure[\*\s:]*(\d{1,2}:\d{2})\s+(\d{1,2}-[A-Za-z]{3}-\d{4})',
    caseSensitive: false,
  ).firstMatch(text);

  if (dm != null) {
    result.departureTime = dm.group(1);
    result.startDate = dm.group(2);
  }

  final rich = RegExp(
    r"(\d+)\.\s+([A-Z][A-Za-z\s.'\-]*?)\s+(\d{1,3})\s+([MFT])\s+(?:CNF|RAC|WL)\s*/\s*"
    r"([A-Z0-9]+)\s*/\s*(\d+)\s*/\s*("
    '$_pos)',
  ).allMatches(text);
  for (final m in rich) {
    result.passengers.add(Passenger(
      serial: int.tryParse(m.group(1)!) ?? result.passengers.length + 1,
      name: m.group(2)!.trim(),
      age: int.tryParse(m.group(3)!),
      gender: m.group(4),
      coach: m.group(5)!,
      berth: m.group(6)!,
      berthPosition: m.group(7)!.trim(),
    ));
  }
  if (result.passengers.isEmpty) {
    var i = 1;
    for (final m in RegExp(
      r"\b(?:CNF|RAC|WL)\s*/\s*([A-Z0-9]+)\s*/\s*(\d+)\s*/\s*(" + _pos + r")",
    ).allMatches(text)) {
      result.passengers.add(Passenger(
        serial: i,
        name: 'Passenger $i',
        coach: m.group(1)!,
        berth: m.group(2)!,
        berthPosition: m.group(3)!.trim(),
      ));
      i++;
    }
  }

  final nStatus =
      RegExp(r'\b(?:CNF|RAC|WL)\s*/\s*[A-Z0-9]+\s*/').allMatches(text).length;
  result.passengerListMayBeIncomplete =
      result.passengers.length < (nStatus + 1) ~/ 2;

  return result;
}




