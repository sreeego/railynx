// Rail API Service -- integrates with RailRadar API (https://api.railradar.in/v1)
// Provides:
//   1. Real-time coach composition (ordered coach codes for any Indian Railways train)
//   2. Live running status (current station, delay minutes, platform, next halt)
//   3. Full route and timetable
//
// DESIGN PRINCIPLES:
//   * Offline-first: if offline, gracefully returns null and the app uses local templates.
//   * Secure & flexible: pre-configured with RailRadar key, user-configurable in Settings.
//   * Natural accessibility summaries for visually impaired passengers.

import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

class ErailLiveStatus {
  final String trainNumber;
  final String trainName;
  final String currentStation;
  final String? currentStationName;
  final String? nextHaltName;
  final String? platform;
  final int delayMinutes;
  final String statusDescription;
  final DateTime lastUpdated;

  ErailLiveStatus({
    required this.trainNumber,
    required this.trainName,
    required this.currentStation,
    this.currentStationName,
    this.nextHaltName,
    this.platform,
    required this.delayMinutes,
    required this.statusDescription,
    required this.lastUpdated,
  });

  bool get isRunningOnTime => delayMinutes <= 5;

  String get summaryText {
    final stn = currentStationName ?? currentStation;
    final platText = (platform != null && platform!.isNotEmpty) ? ' on Platform $platform' : '';
    final nextText = (nextHaltName != null && nextHaltName!.isNotEmpty) ? ' Next halt is $nextHaltName.' : '';

    if (isRunningOnTime) {
      return '$trainName is currently running on time at $stn$platText.$nextText';
    }
    return '$trainName is running late by $delayMinutes minutes at $stn$platText.$nextText';
  }
}

class ErailService {
  static const String _railRadarBaseUrl = 'https://api.railradar.in/v1';
  static const String _defaultKey = 'rg_5ca11900957a4732abc2ba01edf6b0b1';
  static const String _prefApiKey = 'railradar_api_key';
  static const Duration _timeout = Duration(seconds: 10);

  static final Map<String, List<String>> _coachCompositionCache = {};

  /// Retrieves the saved API key, defaulting to the pre-configured RailRadar key.
  static Future<String> getApiKey() async {
    final prefs = await SharedPreferences.getInstance();
    final key = prefs.getString(_prefApiKey)?.trim();
    if (key != null && key.isNotEmpty) return key;
    return _defaultKey;
  }

  /// Saves custom API key into SharedPreferences.
  static Future<void> setApiKey(String key) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefApiKey, key.trim());
  }

  /// Fetches the ordered list of coach IDs (e.g. ['ENG', 'LPR', 'B1', 'S1', ...])
  /// for a given train number from RailRadar API.
  static Future<List<String>?> fetchCoachComposition(String trainNumber) async {
    final cleanTrain = trainNumber.trim();
    if (_coachCompositionCache.containsKey(cleanTrain)) {
      debugPrint('[RAILYNX API] Using cached coach composition for $cleanTrain');
      return _coachCompositionCache[cleanTrain];
    }

    final key = await getApiKey();
    final url = Uri.parse('$_railRadarBaseUrl/trains/$cleanTrain/coaches');
    final headers = {
      'Authorization': 'Bearer $key',
      'x-api-key': key,
    };

    try {
      debugPrint('[RAILYNX API] Fetching coach composition from RailRadar for $cleanTrain...');
      final response = await http.get(url, headers: headers).timeout(_timeout);

      if (response.statusCode == 200) {
        final body = jsonDecode(response.body);
        if (body is Map && body['success'] == true && body['data'] != null) {
          final data = body['data'];
          final List<String> coaches = [];

          // 1. Try parsed rake list
          if (data['rake'] is List) {
            for (final c in data['rake']) {
              if (c is Map && c['code'] != null) {
                final code = c['code'].toString().trim();
                if (code.isNotEmpty) coaches.add(code);
              }
            }
          }

          // 2. Fallback to hyphenated coachPosition string: e.g. "ENG-LPR-GEN-B1-S1..."
          if (coaches.isEmpty && data['coachPosition'] is String) {
            final rawPos = (data['coachPosition'] as String).trim();
            if (rawPos.isNotEmpty) {
              coaches.addAll(rawPos.split('-').map((s) => s.trim()).where((s) => s.isNotEmpty));
            }
          }

          if (coaches.isNotEmpty) {
            debugPrint('[RAILYNX API] Successfully fetched ${coaches.length} coaches for $cleanTrain: $coaches');
            _coachCompositionCache[cleanTrain] = coaches;
            return coaches;
          }
        }
      } else {
        debugPrint('[RAILYNX API] RailRadar error ${response.statusCode}: ${response.body}');
      }
    } catch (e) {
      debugPrint('[RAILYNX API] Network exception fetching coach composition: $e');
    }

    return null;
  }

  /// Fetches live train running status online from RailRadar API.
  static Future<ErailLiveStatus?> fetchLiveStatus(String trainNumber) async {
    final cleanTrain = trainNumber.trim();
    final key = await getApiKey();
    final url = Uri.parse('$_railRadarBaseUrl/trains/$cleanTrain/live');
    final headers = {
      'Authorization': 'Bearer $key',
      'x-api-key': key,
    };

    try {
      debugPrint('[RAILYNX API] Fetching live status from RailRadar for $cleanTrain...');
      final response = await http.get(url, headers: headers).timeout(_timeout);

      if (response.statusCode == 200) {
        final body = jsonDecode(response.body);
        if (body is Map && body['success'] == true && body['data'] != null) {
          final data = body['data'];
          final trainName = data['trainName']?.toString() ?? 'Train $cleanTrain';
          final delay = int.tryParse(data['delayMinutes']?.toString() ?? '0') ?? 0;
          final currentLoc = data['currentLocation'] as Map?;
          final currentStnCode = currentLoc?['stationCode']?.toString() ?? 'En route';
          final currentStnName = currentLoc?['stationName']?.toString();
          final nextHalt = data['nextHalt'] as Map?;
          final nextHaltName = nextHalt?['stationName']?.toString();

          // Extract platform from route if available
          String? platform;
          if (data['route'] is List && (data['route'] as List).isNotEmpty) {
            final firstHalt = (data['route'] as List).first;
            if (firstHalt is Map && firstHalt['platform'] != null) {
              platform = firstHalt['platform'].toString();
            }
          }

          final statusDesc = data['status']?.toString() ?? (delay > 0 ? 'Late by $delay mins' : 'On time');

          return ErailLiveStatus(
            trainNumber: cleanTrain,
            trainName: trainName,
            currentStation: currentStnCode,
            currentStationName: currentStnName,
            nextHaltName: nextHaltName,
            platform: platform,
            delayMinutes: delay,
            statusDescription: statusDesc,
            lastUpdated: DateTime.now(),
          );
        }
      }
    } catch (e) {
      debugPrint('[RAILYNX API] RailRadar live status fetch exception: $e');
    }

    return null;
  }

  /// Clears in-memory cache.
  static void clearCache() {
    _coachCompositionCache.clear();
  }
}
