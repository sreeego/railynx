import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:railnav_app/beacon_auth.dart';

List<int> generateBeaconPayload({
  required String secret,
  required String trainId,
  required String coachId,
  required int counter,
}) {
  // Layout:
  // [0..4]: train ID, ASCII, 5 bytes (NUL-padded)
  // [5]: coach ID, 1 byte ASCII
  // [6..7]: counter, uint16 little-endian
  // [8..11]: truncated HMAC-SHA256 (first 4 bytes)
  final trainBytes = List<int>.filled(5, 0);
  final encodedTrain = ascii.encode(trainId);
  for (var i = 0; i < encodedTrain.length && i < 5; i++) {
    trainBytes[i] = encodedTrain[i];
  }

  final coachByte = ascii.encode(coachId).first;
  final counterLow = counter & 0xFF;
  final counterHigh = (counter >> 8) & 0xFF;

  final data = <int>[
    ...trainBytes,
    coachByte,
    counterLow,
    counterHigh,
  ];

  final secretBytes = utf8.encode(secret);
  final fullMac = Hmac(sha256, secretBytes).convert(data).bytes;
  final mac4 = fullMac.sublist(0, 4);

  return <int>[
    ...data,
    ...mac4,
  ];
}

void main() {
  const testSecret = 'RAILYNX_SECRET_KEY_2026';

  group('BeaconAuth - Cryptographic Authentication & Replay Protection', () {
    test('accepts genuine authenticated beacon payload', () {
      final auth = BeaconAuth(testSecret);
      final payload = generateBeaconPayload(
        secret: testSecret,
        trainId: '16792',
        coachId: 'B',
        counter: 100,
      );

      final result = auth.verify(payload);
      expect(result.isValid, isTrue);
      expect(result.trainId, '16792');
      expect(result.coachId, 'B');
      expect(result.counter, 100);
      expect(result.reason, isNull);
    });

    test('advances counter legitimately on subsequent advertisements', () {
      final auth = BeaconAuth(testSecret);
      final p1 = generateBeaconPayload(
        secret: testSecret,
        trainId: '16792',
        coachId: 'B',
        counter: 101,
      );
      final p2 = generateBeaconPayload(
        secret: testSecret,
        trainId: '16792',
        coachId: 'B',
        counter: 102,
      );

      expect(auth.verify(p1).isValid, isTrue);
      expect(auth.verify(p2).isValid, isTrue);
    });

    test('rejects replayed packet with duplicate counter', () {
      final auth = BeaconAuth(testSecret);
      final p1 = generateBeaconPayload(
        secret: testSecret,
        trainId: '16792',
        coachId: 'B',
        counter: 200,
      );

      expect(auth.verify(p1).isValid, isTrue);

      // Attempt to replay p1
      final replay = auth.verify(p1);
      expect(replay.isValid, isFalse);
      expect(replay.reason, contains('possible replay'));
    });

    test('rejects replayed packet with backward counter', () {
      final auth = BeaconAuth(testSecret);
      final p1 = generateBeaconPayload(
        secret: testSecret,
        trainId: '16792',
        coachId: 'B',
        counter: 300,
      );
      final stale = generateBeaconPayload(
        secret: testSecret,
        trainId: '16792',
        coachId: 'B',
        counter: 295,
      );

      expect(auth.verify(p1).isValid, isTrue);

      final staleResult = auth.verify(stale);
      expect(staleResult.isValid, isFalse);
      expect(staleResult.reason, contains('possible replay'));
    });

    test('rejects packet signed with wrong secret', () {
      final auth = BeaconAuth(testSecret);
      final fakePayload = generateBeaconPayload(
        secret: 'ATTACKER_INCORRECT_KEY',
        trainId: '16792',
        coachId: 'B',
        counter: 1,
      );

      final result = auth.verify(fakePayload);
      expect(result.isValid, isFalse);
      expect(result.reason, contains('MAC mismatch'));
    });

    test('rejects tampered coach ID', () {
      final auth = BeaconAuth(testSecret);
      final genuine = generateBeaconPayload(
        secret: testSecret,
        trainId: '16792',
        coachId: 'B',
        counter: 1,
      );

      // Attacker changes coach 'B' to 'A' without updating MAC
      final tampered = List<int>.from(genuine);
      tampered[5] = ascii.encode('A').first;

      final result = auth.verify(tampered);
      expect(result.isValid, isFalse);
      expect(result.reason, contains('MAC mismatch'));
    });

    test('rejects tampered train ID', () {
      final auth = BeaconAuth(testSecret);
      final genuine = generateBeaconPayload(
        secret: testSecret,
        trainId: '16792',
        coachId: 'B',
        counter: 1,
      );

      // Attacker tampers train byte
      final tampered = List<int>.from(genuine);
      tampered[0] = ascii.encode('2').first;

      final result = auth.verify(tampered);
      expect(result.isValid, isFalse);
      expect(result.reason, contains('MAC mismatch'));
    });

    test('rejects unexpected payload length', () {
      final auth = BeaconAuth(testSecret);
      final legacyPayload = [0x31, 0x36, 0x37, 0x39, 0x32, 0x42]; // 6 bytes

      final result = auth.verify(legacyPayload);
      expect(result.isValid, isFalse);
      expect(result.reason, contains('unexpected payload length'));
    });
  });
}
