import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

class GeminiOcrService {
  static const String _apiKey = String.fromEnvironment('GEMINI_API_KEY');
  static const String _model = 'gemini-3.5-flash-lite';

  static Future<String?> extractTicketText({
    required Uint8List imageBytes,
    required String mimeType,
    String? existingOcrText,
  }) async {
    if (_apiKey.isEmpty) {
      debugPrint('[RAILYNX GEMINI] ERROR: GEMINI_API_KEY is empty.');
      return null;
    }

    if (imageBytes.isEmpty) {
      debugPrint('[RAILYNX GEMINI] ERROR: image is empty.');
      return null;
    }

    const prompt = '''
You are an Indian Railways e-ticket OCR correction system.

Read the attached ticket IMAGE. The image is the authoritative source.
The existing ML Kit OCR below is only a hint and may contain errors.

Your output will be passed directly into an existing railway-ticket parser.

Return ONLY this compact canonical format:

PNR: <10 digit PNR>
<5 digit train number> / <TRAIN NAME> (<CLASS CODE>)
Booked From <BOARDING STATION NAME> (<BOARDING STATION CODE>)
<DESTINATION STATION NAME> (<DESTINATION STATION CODE>)
Departure <HH:MM> <DD-MMM-YYYY>
1. <PASSENGER NAME> <AGE> <GENDER> <CNF/RAC/WL> / <COACH> / <BERTH> / <BERTH POSITION>
2. <PASSENGER NAME> <AGE> <GENDER> <CNF/RAC/WL> / <COACH> / <BERTH> / <BERTH POSITION>

STRICT RULES:

- Return ONLY the ticket data. No explanation.
- Do NOT output JSON.
- Do NOT output markdown or code fences.
- Do NOT include distance.
- Do NOT include quota descriptions.
- Do NOT include "Gender M F".
- Do NOT include booking/payment/fare/GST information.
- Do NOT include advertisements or railway notices.
- Do NOT include phone numbers, URLs, or unrelated text.
- Do NOT repeat information.
- Do NOT invent unreadable information.
- Preserve all readable numbers exactly.
- Correct obvious OCR errors only when the IMAGE makes the correction clear.
- The boarding station MUST be followed by its station code in parentheses.
- The destination station MUST be followed by its station code in parentheses.
- Normalize station names to uppercase.
- The train name must contain ONLY the actual train name.
- Do NOT append distance, quota, gender, station names, or other information to the train name.
- Use the actual class code when readable, such as 1A, 2A, 3A, 3E, CC, EC, SL or 2S.
- Preserve every passenger.
- Preserve each passenger's CNF/RAC/WL, coach, berth and berth position.
- If a value cannot be confidently read, omit that value rather than guessing.
- Keep the output short and parser-friendly.

Example:

PNR: 4643515405
12076 / CLT JANSHATABDI (2S)
Booked From KOLLAM JN (QLN)
ERNAKULAM JN (ERS)
Departure 05:55 28-Dec-2025
1. JOHN DOE 25 M CNF / D2 / 33 / LOWER

Existing ML Kit OCR:
''';

    final uri = Uri.parse(
      'https://generativelanguage.googleapis.com/v1beta/models/'
      '$_model:generateContent',
    );

    final body = {
      'contents': [
        {
          'role': 'user',
          'parts': [
            {
              'inlineData': {
                'mimeType': mimeType,
                'data': base64Encode(imageBytes),
              },
            },
            {
              'text': '$prompt\n${existingOcrText ?? '(none)'}',
            },
          ],
        },
      ],
      'generationConfig': {
        'temperature': 0.0,
        'maxOutputTokens': 1200,
      },
    };

    for (var attempt = 1; attempt <= 3; attempt++) {
      try {
        debugPrint(
          '[RAILYNX GEMINI] Request attempt $attempt/3',
        );

        final response = await http
            .post(
              uri,
              headers: {
                'Content-Type': 'application/json',
                'x-goog-api-key': _apiKey,
              },
              body: jsonEncode(body),
            )
            .timeout(const Duration(seconds: 45));

        debugPrint(
          '[RAILYNX GEMINI] HTTP ${response.statusCode}',
        );

        if (response.statusCode < 200 || response.statusCode >= 300) {
          final errorBody = response.body.length > 1200
              ? response.body.substring(0, 1200)
              : response.body;

          debugPrint(
            '[RAILYNX GEMINI] API ERROR: $errorBody',
          );
          return null;
        }

        final decoded = jsonDecode(response.body);
        final candidates = decoded['candidates'];

        if (candidates is! List || candidates.isEmpty) {
          debugPrint('[RAILYNX GEMINI] No candidates returned.');
          return null;
        }

        final content = candidates[0]['content'];
        final parts = content?['parts'];

        if (parts is! List) {
          debugPrint('[RAILYNX GEMINI] No response parts.');
          return null;
        }

        final textParts = parts
            .whereType<Map>()
            .map((part) => part['text'])
            .whereType<String>()
            .toList();

        if (textParts.isEmpty) {
          debugPrint('[RAILYNX GEMINI] Response contained no text.');
          return null;
        }

        final result = textParts.join('\n').trim();

        if (result.isEmpty) {
          debugPrint('[RAILYNX GEMINI] Empty text response.');
          return null;
        }

        return result;
      } catch (e, st) {
        debugPrint(
          '[RAILYNX GEMINI] Attempt $attempt failed: $e',
        );

        if (attempt < 3) {
          await Future.delayed(const Duration(seconds: 1));
        } else {
          debugPrint('$st');
        }
      }
    }

    return null;
  }
}
