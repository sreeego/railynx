import 'package:flutter_test/flutter_test.dart';
import 'package:railnav_app/ticket_parser.dart';

void main() {
  group('TicketParser - Explicit Station Field Variations', () {
    test('extracts From with colon and To with colon', () {
      const text = '''
PNR: 4521893321
16792 / PALARUVI EXP (SL)
From: TRIVANDRUM CNTL (TVC)
To: ERNAKULAM JN (ERS)
Departure 05:55 28-Dec-2025
1. ANIL KUMAR 34 M CNF / S3 / 21 / LOWER
''';
      final t = parseErsText(text);
      expect(t.boardingStation, 'TRIVANDRUM CNTL');
      expect(t.boardingCode, 'TVC');
      expect(t.toStation, 'ERNAKULAM JN');
      expect(t.toCode, 'ERS');
      expect(t.pnr, '4521893321');
      expect(t.trainNumber, '16792');
      expect(t.trainName, 'PALARUVI EXP');
      expect(t.classCode, 'SL');
      expect(t.departureTime, '05:55');
      expect(t.startDate, '28-Dec-2025');
      expect(t.coach, 'S3');
      expect(t.berth, '21');
      expect(t.berthPosition, 'LOWER');
    });

    test('extracts Booked From with colon and Booked To with colon', () {
      const text = '''
PNR: 9876543210
12076 / CLT JANSHATABDI (2S)
Booked From: KOLLAM JN (QLN)
Booked To: KOZHIKKODE (CLT)
Departure 06:15 15-Jan-2026
1. SREERAG M 24 M CNF / D1 / 45 / WINDOW SIDE
''';
      final t = parseErsText(text);
      expect(t.boardingStation, 'KOLLAM JN');
      expect(t.boardingCode, 'QLN');
      expect(t.toStation, 'KOZHIKKODE');
      expect(t.toCode, 'CLT');
      expect(t.pnr, '9876543210');
      expect(t.coach, 'D1');
      expect(t.berth, '45');
    });

    test('extracts Booked From without colon and To without colon', () {
      const text = '''
PNR: 1122334455
20634 / VANDE BHARAT EXP (CC)
Booked From KASARAGOD (KGQ)
To THIRUVANANTHAPURAM CENTRAL (TVC)
Departure 14:30 10-Feb-2026
1. PRIYA NAIR 29 F CNF / C2 / 12 / AISLE
''';
      final t = parseErsText(text);
      expect(t.boardingStation, 'KASARAGOD');
      expect(t.boardingCode, 'KGQ');
      expect(t.toStation, 'THIRUVANANTHAPURAM CENTRAL');
      expect(t.toCode, 'TVC');
      expect(t.trainNumber, '20634');
      expect(t.classCode, 'CC');
    });

    test('extracts From without colon and To without colon', () {
      const text = '''
PNR: 5566778899
16302 / VENAD EXP (2S)
From SHORANUR JN (SRR)
To ALAPPUZHA (ALLP)
Departure 08:20 04-Mar-2026
1. RAHUL V 42 M CNF / D3 / 18 / NO CHOICE
''';
      final t = parseErsText(text);
      expect(t.boardingStation, 'SHORANUR JN');
      expect(t.boardingCode, 'SRR');
      expect(t.toStation, 'ALAPPUZHA');
      expect(t.toCode, 'ALLP');
    });
  });

  group('TicketParser - Noisy OCR and Station Collision Resistance', () {
    test('does not mistake passenger status or choice tokens for station names', () {
      // Specifically testing the bug where NF (C) or CE (CHOI) was picked
      const text = '''
Electronic Reservation Slip
PNR: 1234567890
12626 / KERALA EXP (3A)
From: TRIVANDRUM CNTL (TVC)
To: ERNAKULAM JN (ERS)
Departure 11:15 12-Apr-2026
Passenger Details
# Name Age Gender Booking Status Current Status
1. ARUN GEORGE 30 M CNF / B2 / 31 / NO CHOICE (CHOI) NF (C)
''';
      final t = parseErsText(text);
      expect(t.boardingStation, 'TRIVANDRUM CNTL');
      expect(t.boardingCode, 'TVC');
      expect(t.toStation, 'ERNAKULAM JN');
      expect(t.toCode, 'ERS');
      expect(t.boardingCode, isNot('C'));
      expect(t.toCode, isNot('CHOI'));
    });

    test('tolerates multiple arbitrary station-like tokens in remarks/ads', () {
      const text = '''
Indian Railways Safety Notice
Visit NEW DELHI (NDLS) Tourism Desk or MUMBAI CENTRAL (MMCT)
PNR: 9988776655
12076 / CLT JANSHATABDI (2S)
From: TRIVANDRUM CNTL (TVC)
To: ERNAKULAM JN (ERS)
Departure 05:55 28-Dec-2025
1. PASSENGER ONE 28 M CNF / D2 / 33 / NO CHOICE
''';
      final t = parseErsText(text);
      expect(t.boardingStation, 'TRIVANDRUM CNTL');
      expect(t.boardingCode, 'TVC');
      expect(t.toStation, 'ERNAKULAM JN');
      expect(t.toCode, 'ERS');
    });

    test('handles missing optional fields safely', () {
      const text = '''
PNR: 1234567890
12076 / CLT JANSHATABDI (2S)
Booked From KOLLAM JN (QLN)
ERNAKULAM JN (ERS)
1. PASSENGER 20 M CNF / D1 / 10 / WINDOW
''';
      final t = parseErsText(text);
      expect(t.pnr, '1234567890');
      expect(t.trainNumber, '12076');
      expect(t.departureTime, isNull);
      expect(t.startDate, isNull);
      expect(t.hasEnoughToProceed, isTrue);
    });

    test('extracts multiple passengers with distinct berths and coaches', () {
      const text = '''
PNR: 4433221100
16792 / PALARUVI EXP (SL)
From: ERS (ERS)
To: TVC (TVC)
Departure 16:00 01-May-2026
1. PASSENGER A 22 M CNF / S1 / 12 / LOWER
2. PASSENGER B 25 F CNF / S2 / 14 / MIDDLE
3. PASSENGER C 55 M CNF / S2 / 15 / UPPER
''';
      final t = parseErsText(text);
      expect(t.passengers.length, 3);
      expect(t.multipleCoachesDetected, isTrue);
      expect(t.allCoachesFound, ['S1', 'S2']);
      expect(t.passengers[0].coach, 'S1');
      expect(t.passengers[1].coach, 'S2');
      expect(t.passengers[2].coach, 'S2');
    });
  });
}
