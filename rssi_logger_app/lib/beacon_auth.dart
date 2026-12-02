// Beacon authentication -- verifies the HMAC-signed payload from
// esp32_beacon_secure.ino and rejects an unsigned/forged/replayed beacon.
//
// THREAT MODEL (same honesty as the firmware comment): defends against
// someone broadcasting a fake "RN-A" without SHARED_SECRET. Does not
// defend against SHARED_SECRET being extracted from a beacon's flash, or
// against a replay captured and repeated within the same boot session
// faster than the counter advances -- see the firmware file for the full
// statement, don't overclaim this in a viva.
//
// NOT YET WIRED into detection_screen.dart -- this is a standalone,
// traced-and-tested module (see security/hmac_test_vectors.py for the
// authoritative byte-level trace this was written against). Integrating
// it means switching detection_screen.dart's beacon parsing from "last
// byte is the coach ID" to "verify(), then read .coachId" -- see
// SECURITY_INTEGRATION.md for the exact change, done as a deliberate
// separate step so it doesn't get tangled with your working BLE scan fix.
//
// Byte layout (traced end-to-end against the Python reference before
// writing this):
//   input mfgBytes (12 bytes, AFTER the 2-byte company-id prefix that
//   flutter_blue_plus's manufacturerData[0xFFFF] already strips):
//     [0:5)  train ID, ASCII, NUL-padded
//     [5:6)  coach ID
//     [6:8)  counter, uint16 little-endian
//     [8:12) truncated HMAC-SHA256 (first 4 bytes)
import 'dart:convert';
import 'package:crypto/crypto.dart';

class BeaconAuthResult {
  final bool isValid;
  final String? trainId;
  final String? coachId;
  final int? counter;
  final String? reason;

  BeaconAuthResult.valid({required this.trainId, required this.coachId, required this.counter})
      : isValid = true,
        reason = null;
  BeaconAuthResult.invalid(this.reason)
      : isValid = false,
        trainId = null,
        coachId = null,
        counter = null;
}

class BeaconAuth {
  final List<int> _secretBytes;
  final Map<String, int> _lastCounter = {};

  BeaconAuth(String secret) : _secretBytes = utf8.encode(secret);

  BeaconAuthResult verify(List<int> mfgBytes) {
    if (mfgBytes.length != 12) {
      return BeaconAuthResult.invalid('unexpected payload length ${mfgBytes.length} (want 12)');
    }

    final trainBytes = mfgBytes.sublist(0, 5);
    final trainId = String.fromCharCodes(trainBytes.where((b) => b != 0));
    final coachId = String.fromCharCode(mfgBytes[5]);
    final counter = mfgBytes[6] | (mfgBytes[7] << 8); // little-endian
    final receivedMac = mfgBytes.sublist(8, 12);

    final data = <int>[...trainBytes, mfgBytes[5], mfgBytes[6], mfgBytes[7]];
    final fullMac = Hmac(sha256, _secretBytes).convert(data).bytes;
    final expectedMac = fullMac.sublist(0, 4);

    var match = true;
    for (var i = 0; i < 4; i++) {
      if (expectedMac[i] != receivedMac[i]) match = false;
    }
    if (!match) {
      return BeaconAuthResult.invalid('MAC mismatch -- unsigned or forged beacon');
    }

    // Replay check: counter should advance. Tolerate a wraparound (uint16
    // rolls over ~every 18 hours of beacon uptime) by only rejecting a
    // SMALL backward or repeated step, which is what replaying a recently
    // captured advertisement would look like -- a large backward jump is
    // treated as a legitimate wrap/reboot, not an attack.
    final key = '$trainId-$coachId';
    final last = _lastCounter[key];
    if (last != null && counter <= last && (last - counter) < 30000) {
      return BeaconAuthResult.invalid('counter did not advance -- possible replay');
    }
    _lastCounter[key] = counter;

    return BeaconAuthResult.valid(trainId: trainId, coachId: coachId, counter: counter);
  }
}

