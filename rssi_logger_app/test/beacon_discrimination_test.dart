import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:railnav_app/beacon_auth.dart';
import 'package:railnav_app/detection_screen.dart';

void main() {
  group('Beacon Signal Discrimination & Security Tests', () {
    final beaconAuth = BeaconAuth('test_secret_not_real');

    test('Valid 12-byte HMAC packet produces valid BeaconAuthResult', () {
      final trainBytes = '16792'.codeUnits;
      const coachByte = 0x42;
      const counterLow = 10;
      const counterHigh = 0;

      final dataToSign = <int>[
        ...trainBytes,
        coachByte,
        counterLow,
        counterHigh,
      ];
      final secretBytes = 'test_secret_not_real'.codeUnits;
      final mac = Hmac(sha256, secretBytes).convert(dataToSign).bytes.sublist(0, 4);

      final fullPacket = <int>[...dataToSign, ...mac];
      final res = beaconAuth.verify(fullPacket);
      expect(res.isValid, isTrue);
      expect(res.trainId, '16792');
      expect(res.coachId, 'B');
      expect(res.counter, 10);
    });

    test('InspectedSignal properly classifies accepted vs rejected dispositions', () {
      final accepted = InspectedSignal(
        id: 'AA:BB:CC:DD:EE:01',
        displayName: 'RailNav-Coach-B',
        coachId: 'B',
        trainNumber: '16792',
        rssi: -62,
        disposition: SignalDisposition.verifiedAccepted,
        reason: 'Verified RailNav Beacon',
        lastSeen: DateTime.now(),
      );
      expect(accepted.isAccepted, isTrue);

      final foreign = InspectedSignal(
        id: '11:22:33:44:55:66',
        displayName: 'OnePlus Buds',
        rssi: -80,
        disposition: SignalDisposition.rejectedForeignSignal,
        reason: 'Foreign BLE signal',
        lastSeen: DateTime.now(),
      );
      expect(foreign.isAccepted, isFalse);

      final trainMismatch = InspectedSignal(
        id: 'AA:BB:CC:DD:EE:02',
        displayName: 'RN-A',
        coachId: 'A',
        trainNumber: '12626',
        rssi: -70,
        disposition: SignalDisposition.rejectedTrainMismatch,
        reason: 'Train mismatch',
        lastSeen: DateTime.now(),
      );
      expect(trainMismatch.isAccepted, isFalse);

      final authFailed = InspectedSignal(
        id: 'AA:BB:CC:DD:EE:03',
        displayName: 'RN-C',
        coachId: 'C',
        rssi: -65,
        disposition: SignalDisposition.rejectedAuthFailure,
        reason: 'HMAC signature invalid',
        lastSeen: DateTime.now(),
      );
      expect(authFailed.isAccepted, isFalse);
    });
  });
}
