import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:railnav_app/erail_service.dart';
import 'package:railnav_app/train_layout.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    ErailService.clearCache();
  });

  group('RailRadar API Key and State Tests', () {
    test('Defaults to pre-configured RailRadar API key', () async {
      final key = await ErailService.getApiKey();
      expect(key, startsWith('rg_'));
    });

    test('Saves and retrieves custom API key correctly', () async {
      await ErailService.setApiKey('rg_custom_test_key');
      final key = await ErailService.getApiKey();
      expect(key, equals('rg_custom_test_key'));
    });

    test('ErailLiveStatus formats on-time and delay strings properly with platform and next halt', () {
      final onTime = ErailLiveStatus(
        trainNumber: '16792',
        trainName: 'Palaruvi Express',
        currentStation: 'PGT',
        currentStationName: 'Palakkad Jn',
        nextHaltName: 'Ottappalam',
        platform: '1',
        delayMinutes: 0,
        statusDescription: 'On time',
        lastUpdated: DateTime.now(),
      );
      expect(onTime.isRunningOnTime, isTrue);
      expect(onTime.summaryText, contains('running on time'));
      expect(onTime.summaryText, contains('Palakkad Jn on Platform 1'));
      expect(onTime.summaryText, contains('Next halt is Ottappalam'));

      final lateTrain = ErailLiveStatus(
        trainNumber: '16792',
        trainName: 'Palaruvi Express',
        currentStation: 'KTYM',
        currentStationName: 'Kottayam',
        delayMinutes: 25,
        statusDescription: 'Late by 25 mins',
        lastUpdated: DateTime.now(),
      );
      expect(lateTrain.isRunningOnTime, isFalse);
      expect(lateTrain.summaryText, contains('late by 25 minutes'));
    });
  });

  group('TrainLayoutDatabase.fetchAndCache Tests', () {
    test('Returns built-in layout for 16792 instantly', () async {
      final layout = await TrainLayoutDatabase.fetchAndCache(trainNumber: '16792');
      expect(layout.trainNumber, equals('16792'));
      expect(layout.rakeType, equals(RakeType.icf));
      expect(layout.coaches.map((c) => c.id), containsAll(['S1', 'S2', 'B1']));
    });
  });
}
