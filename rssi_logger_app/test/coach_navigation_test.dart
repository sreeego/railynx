import 'package:flutter_test/flutter_test.dart';
import 'package:railnav_app/train_layout.dart';
import 'package:railnav_app/coach_navigator.dart';

void main() {
  group('TrainLayout Tests', () {
    test('Built-in layout for 16792 loads with correct rake type and coaches', () {
      final layout = TrainLayoutDatabase.builtIn('16792');
      expect(layout, isNotNull);
      expect(layout!.rakeType, equals(RakeType.icf));
      expect(layout.coaches.map((c) => c.id).toList(), containsAll(['S1', 'S2', 'B1', 'GEN']));
    });

    test('Walking distance and coach count calculation', () {
      final layout = TrainLayoutDatabase.builtIn('16792')!;
      // S1 to S4: S1 -> S2 -> S3 -> S4 (3 coach lengths)
      final dist = layout.walkingDistance('S1', 'S4');
      expect(dist, isNotNull);
      expect(dist!, greaterThan(60.0)); // ~22.3m * 3 = 66.9m
      expect(layout.coachesBetween('S1', 'S4'), equals(2)); // S2 and S3 in between
      expect(layout.direction('S1', 'S4'), equals('toward tail'));

      // Backward: S4 to S1
      final backDist = layout.walkingDistance('S4', 'S1');
      expect(backDist, isNotNull);
      expect(backDist!, lessThan(0));
      expect(layout.direction('S4', 'S1'), equals('toward engine'));

      // Same coach
      expect(layout.walkingDistance('S1', 'S1'), equals(0.0));
      expect(layout.direction('S1', 'S1'), equals('same coach'));
    });

    test('Infers LHB rake type when coach codes start with L', () {
      final layout = TrainLayoutDatabase.fromCoachList(
        trainNumber: '12431',
        trainName: 'Rajdhani Express',
        orderedCoachIds: ['ENG', 'LSLRD', 'LB1', 'LB2', 'LA1', 'LH1', 'LSLR2'],
      );
      expect(layout.rakeType, equals(RakeType.lhb));
      expect(layout.coaches.first.doors, isEmpty); // Engine has no passenger doors
      expect(layout.coaches[1].doors.first.widthMeters, closeTo(0.92, 0.01)); // LHB door width
    });
  });

  group('CoachNavigator Guidance & Safety Tests', () {
    final layout = TrainLayoutDatabase.builtIn('16792')!;

    test('Guidance when multiple coaches away', () {
      final nav = CoachNavigator(layout: layout, targetCoachId: 'S4');
      final res = nav.navigate(currentCoachId: 'S1', currentRssiDbm: -75);

      expect(res.isAtTargetCoach, isFalse);
      expect(res.direction, equals(NavDirection.towardTail));
      expect(res.coachesBetween, equals(2));
      expect(res.proximityWarningActive, isFalse);
      expect(res.voiceSummary, contains('toward the tail of the train'));
      expect(res.voiceSummary, contains('coach S4 is approximately'));
      expect(res.voiceSummary, contains('pass 2 coaches'));
    });

    test('Guidance when reached target coach door', () {
      final nav = CoachNavigator(layout: layout, targetCoachId: 'B1');
      // Strong RSSI (-55 dBm > -60 dBm threshold) at the target coach
      final res = nav.navigate(currentCoachId: 'B1', currentRssiDbm: -55);

      expect(res.isAtTargetCoach, isTrue);
      expect(res.proximityWarningActive, isFalse);
      expect(res.voiceSummary, contains('You have reached Coach B1'));
      expect(res.voiceSummary, contains('Door width'));
      expect(res.voiceSummary, contains('directly ahead'));
    });

    test('Platform safety proximity alert when dangerously close to train body', () {
      final nav = CoachNavigator(layout: layout, targetCoachId: 'S2');
      // Extremely high RSSI (-38 dBm > -45 dBm safety threshold)
      final res = nav.navigate(currentCoachId: 'S1', currentRssiDbm: -38);

      expect(res.proximityWarningActive, isTrue);
      expect(res.voiceSummary, contains('Warning. You are very close to the train'));
      expect(res.shortStatus, contains('Too close to train'));
    });
  });
}
