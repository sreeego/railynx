import 'gemini_ocr_service.dart';
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:camera/camera.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:file_picker/file_picker.dart';
import 'package:pdfx/pdfx.dart';
import 'package:device_calendar/device_calendar.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:share_plus/share_plus.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:image/image.dart' as img;
import 'package:shared_preferences/shared_preferences.dart';

import 'ticket_parser.dart';
import 'live_status_parser.dart';
import 'erail_service.dart';

class TicketScreen extends StatefulWidget {
  final void Function(ParsedTicket) onTicketParsed;

  const TicketScreen({
    super.key,
    required this.onTicketParsed,
  });

  @override
  State<TicketScreen> createState() => _TicketScreenState();
}

class _TicketScreenState extends State<TicketScreen> {
  final TextRecognizer _recognizer =
      TextRecognizer(script: TextRecognitionScript.latin);

  final DeviceCalendarPlugin _calendarPlugin =
      DeviceCalendarPlugin();

  final FlutterTts _tts = FlutterTts();

  static const MethodChannel _smsChannel =
      MethodChannel('railynx/sms');

  ParsedTicket? _ticket;
  bool _busy = false;
  String? _statusMessage;
  Timer? _replyTimer;

  @override
  void initState() {
    super.initState();
    _initTts();
  }

  Future<void> _initTts() async {
    try {
      await _tts.setLanguage('en-IN');
      await _tts.setSpeechRate(0.48);
      await _tts.setPitch(1.0);
      await _tts.awaitSpeakCompletion(true);
    } catch (_) {}
  }

  Future<void> _speak(String text) async {
    final cleaned = text
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();

    if (cleaned.isEmpty) return;

    try {
      await _tts.stop();
      await _tts.speak(cleaned);
    } catch (_) {}
  }

  String _ticketSpeech(ParsedTicket t) {
    final parts = <String>[];

    if (t.trainNumber != null) {
      parts.add('Train ${t.trainNumber}');
    }
    if (t.trainName != null &&
        t.trainName!.trim().isNotEmpty) {
      parts.add(t.trainName!.trim());
    }
    if (t.boardingStation != null) {
      parts.add(
        'from ${t.boardingStation}'
        '${t.boardingCode != null ? ', ${t.boardingCode}' : ''}',
      );
    }
    if (t.toStation != null) {
      parts.add(
        'to ${t.toStation}'
        '${t.toCode != null ? ', ${t.toCode}' : ''}',
      );
    }
    if (t.departureTime != null) {
      parts.add('departing at ${t.departureTime}');
    }
    if (t.startDate != null) {
      parts.add('on ${t.startDate}');
    }
    if (t.coach != null) {
      parts.add('coach ${t.coach}');
    }
    if (t.berth != null) {
      parts.add('berth ${t.berth}');
    }

    return parts.join('. ');
  }

  Future<void> _announceParsedTicket(
    ParsedTicket parsed,
  ) async {
    final speech = _ticketSpeech(parsed);

    if (speech.isNotEmpty) {
      await _speak('Ticket details detected. $speech');
    }
  }

  @override
  void dispose() {
    _replyTimer?.cancel();
    _tts.stop();
    _recognizer.close();
    super.dispose();
  }

  // ---------------------------------------------------------------------------
  // Image helpers
  // ---------------------------------------------------------------------------

  Future<String> _cropImage(
    String sourcePath, {
    required double left,
    required double top,
    required double right,
    required double bottom,
    String suffix = 'crop',
  }) async {
    final bytes = await File(sourcePath).readAsBytes();
    final decoded = img.decodeImage(bytes);

    if (decoded == null) return sourcePath;

    final x = (decoded.width * left)
        .round()
        .clamp(0, decoded.width - 1);
    final y = (decoded.height * top)
        .round()
        .clamp(0, decoded.height - 1);
    final x2 = (decoded.width * right)
        .round()
        .clamp(x + 1, decoded.width);
    final y2 = (decoded.height * bottom)
        .round()
        .clamp(y + 1, decoded.height);

    final cropped = img.copyCrop(
      decoded,
      x: x,
      y: y,
      width: x2 - x,
      height: y2 - y,
    );

    final outPath = '${sourcePath}_$suffix.jpg';

    await File(outPath).writeAsBytes(
      img.encodeJpg(cropped, quality: 95),
    );

    return outPath;
  }

  Future<String> _ocrPath(String imagePath) async {
    final inputImage = InputImage.fromFilePath(imagePath);

    // 1. Local OCR first.
    final result = await _recognizer.processImage(inputImage);
    final localText = result.text;

    debugPrint("[RAILYNX OCR] ML Kit text length: ${localText.length}");

    // 2. Gemini vision correction/extraction.
    try {
      final imageBytes = await File(imagePath).readAsBytes();

      final lower = imagePath.toLowerCase();
      final mimeType = lower.endsWith(".png")
          ? "image/png"
          : (lower.endsWith(".webp") ? "image/webp" : "image/jpeg");

      debugPrint(
        "[RAILYNX GEMINI] Sending image: "
        "${imageBytes.length} bytes, $mimeType",
      );

      final geminiText = await GeminiOcrService.extractTicketText(
        imageBytes: imageBytes,
        mimeType: mimeType,
        existingOcrText: localText,
      );

      if (geminiText != null && geminiText.trim().isNotEmpty) {
        debugPrint(
          "[RAILYNX GEMINI] SUCCESS - returned "
          "${geminiText.length} characters",
        );
        return geminiText.trim();
      }

      debugPrint("[RAILYNX GEMINI] No usable response. Falling back to ML Kit.");
    } catch (e, st) {
      debugPrint("[RAILYNX GEMINI] Exception: $e");
      debugPrint(st.toString());
    }

    return localText;
  }

  String _mergeOcrText(List<String> texts) {
    final seen = <String>{};
    final lines = <String>[];

    for (final text in texts) {
      for (final rawLine in text.split('\n')) {
        final line = rawLine
            .replaceAll(RegExp(r'\s+'), ' ')
            .trim();

        if (line.isEmpty) continue;

        final key = line.toUpperCase();

        if (seen.add(key)) {
          lines.add(line);
        }
      }
    }

    return lines.join('\n');
  }

  // ---------------------------------------------------------------------------
  // OCR
  // ---------------------------------------------------------------------------

  Future<void> _runOcrOnImage(
    String imagePath, {
    bool cropTicket = false,
  }) async {
    if (!mounted) return;

    setState(() {
      _busy = true;
      _statusMessage = 'Reading ticket...';
    });

    try {
      final paths = <String>[];

      if (cropTicket) {
        // Camera guide occupies the central 90% x 78%.
        // OCR only this region so surrounding advertisements/background
        // do not become part of the ticket text.
        paths.add(
          await _cropImage(
            imagePath,
            left: 0.05,
            top: 0.11,
            right: 0.95,
            bottom: 0.89,
            suffix: 'ticket',
          ),
        );
      } else {
        paths.add(imagePath);

        // PDF OCR: overlapping crops improve recognition of small
        // station/passenger/coach fields.
        paths.add(
          await _cropImage(
            imagePath,
            left: 0.03,
            top: 0.02,
            right: 0.97,
            bottom: 0.62,
            suffix: 'top',
          ),
        );

        paths.add(
          await _cropImage(
            imagePath,
            left: 0.03,
            top: 0.38,
            right: 0.97,
            bottom: 0.98,
            suffix: 'bottom',
          ),
        );
      }

      final texts = <String>[];

      for (final path in paths) {
        try {
          final text = await _ocrPath(path);
          if (text.trim().isNotEmpty) {
            texts.add(text);
          }
        } catch (_) {}
      }

      final mergedText = _mergeOcrText(texts);
      final parsed = parseErsText(mergedText);

      if (!mounted) return;

      setState(() {
        _ticket = parsed;
        _statusMessage = parsed.hasEnoughToProceed
            ? 'Ticket details detected.'
            : 'Could not detect enough ticket details.';
      });

      if (parsed.hasEnoughToProceed) {
        widget.onTicketParsed(parsed);
        await _announceParsedTicket(parsed);
      } else {
        await _speak(
          'I could not read enough ticket details. '
          'Please place the full ticket inside the guide and try again.',
        );
      }
    } catch (_) {
      if (!mounted) return;

      setState(() {
        _statusMessage = 'Could not read the ticket.';
      });

      await _speak(
        'I could not read the ticket. Please try again.',
      );
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
        });
      }
    }
  }

  // ---------------------------------------------------------------------------
  // Camera
  // ---------------------------------------------------------------------------

  Future<void> _scanWithCamera() async {
    try {
      final cameras = await availableCameras();

      if (cameras.isEmpty) {
        if (!mounted) return;

        setState(() {
          _statusMessage = 'No camera available.';
        });

        await _speak('No camera is available.');
        return;
      }

      if (!mounted) return;

      final imagePath =
          await Navigator.of(context).push<String>(
        MaterialPageRoute(
          builder: (_) => _CameraCaptureScreen(
            camera: cameras.first,
          ),
        ),
      );

      if (imagePath != null) {
        await _runOcrOnImage(
          imagePath,
          cropTicket: true,
        );
      }
    } catch (_) {
      if (!mounted) return;

      setState(() {
        _statusMessage = 'Could not open camera.';
      });

      await _speak('Could not open the camera.');
    }
  }

  // ---------------------------------------------------------------------------
  // PDF
  // ---------------------------------------------------------------------------

  Future<void> _uploadPdf() async {
    final result = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['pdf'],
    );

    if (result.isEmpty || result.single.path == null) {
      return;
    }

    if (!mounted) return;

    setState(() {
      _busy = true;
      _statusMessage = 'Reading PDF...';
    });

    try {
      final pdfPath = result.single.path!;
      final document = await PdfDocument.openFile(pdfPath);
      final texts = <String>[];

      // Process every page instead of only page 1.
      for (var pageNumber = 1;
          pageNumber <= document.pagesCount;
          pageNumber++) {
        final page =
            await document.getPage(pageNumber);

        final pageImage = await page.render(
          width: page.width * 5.0,
          height: page.height * 5.0,
          format: PdfPageImageFormat.png,
        );

        await page.close();

        if (pageImage == null) continue;

        final tempPath =
            '${pdfPath}_page$pageNumber.png';

        await File(tempPath).writeAsBytes(
          pageImage.bytes,
        );

        final paths = <String>[
          tempPath,
          await _cropImage(
            tempPath,
            left: 0.03,
            top: 0.02,
            right: 0.97,
            bottom: 0.62,
            suffix: 'top',
          ),
          await _cropImage(
            tempPath,
            left: 0.03,
            top: 0.38,
            right: 0.97,
            bottom: 0.98,
            suffix: 'bottom',
          ),
        ];

        for (final path in paths) {
          try {
            final text = await _ocrPath(path);
            if (text.trim().isNotEmpty) {
              texts.add(text);
            }
          } catch (_) {}
        }
      }

      await document.close();

      final mergedText = _mergeOcrText(texts);
      final parsed = parseErsText(mergedText);

      if (!mounted) return;

      setState(() {
        _ticket = parsed;
        _statusMessage = parsed.hasEnoughToProceed
            ? 'Ticket details detected from PDF.'
            : 'Could not detect enough ticket details from PDF.';
      });

      if (parsed.hasEnoughToProceed) {
        widget.onTicketParsed(parsed);
        await _announceParsedTicket(parsed);
      } else {
        await _speak(
          'I could not read enough details from the PDF.',
        );
      }
    } catch (_) {
      if (!mounted) return;

      setState(() {
        _statusMessage = 'Could not process the PDF.';
      });

      await _speak(
        'I could not process the PDF. Please try again.',
      );
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
        });
      }
    }
  }

  // ---------------------------------------------------------------------------
  // Calendar
  // ---------------------------------------------------------------------------

  Future<void> _addToCalendar() async {
    final t = _ticket;

    if (t == null ||
        t.startDate == null ||
        t.departureTime == null) {
      setState(() {
        _statusMessage =
            "Missing date/time - can't create calendar event.";
      });
      await _speak('The ticket date or departure time is missing.');
      return;
    }

    try {
      final permission =
          await _calendarPlugin.hasPermissions();

      if (permission.data != true) {
        final requested =
            await _calendarPlugin.requestPermissions();

        if (requested.data != true) {
          setState(() {
            _statusMessage = 'Calendar permission denied.';
          });
          return;
        }
      }

      final calendars =
          await _calendarPlugin.retrieveCalendars();

      final calendarList = calendars.data;

      if (calendarList == null || calendarList.isEmpty) {
        setState(() {
          _statusMessage = 'No calendar found on device.';
        });
        return;
      }

      Calendar? defaultCalendar;

      for (final calendar in calendarList) {
        if (calendar.isDefault == true) {
          defaultCalendar = calendar;
          break;
        }
      }

      defaultCalendar ??= calendarList.first;

      final startTime = _parseDateTime(
        t.startDate!,
        t.departureTime!,
      );

      if (startTime == null) {
        setState(() {
          _statusMessage =
              "Couldn't parse date/time for calendar event.";
        });
        return;
      }

      final event = Event(
        defaultCalendar.id,
        title:
            "Train ${t.trainNumber ?? ''} ${t.trainName ?? ''}"
                .trim(),
        description:
            "PNR: ${t.pnr ?? 'unknown'}  "
            "Coach: ${t.coach ?? '?'}  "
            "Berth: ${t.berth ?? '?'}",
        location: t.boardingStation,
        start: TZDateTime.from(
          startTime,
          local,
        ),
        end: TZDateTime.from(
          startTime.add(
            const Duration(hours: 1),
          ),
          local,
        ),
      );

      final createResult =
          await _calendarPlugin.createOrUpdateEvent(event);

      if (!mounted) return;

      setState(() {
        _statusMessage =
            (createResult?.isSuccess ?? false)
                ? 'Added to calendar.'
                : 'Could not add event.';
      });
    } catch (_) {
      if (!mounted) return;

      setState(() {
        _statusMessage =
            'Could not add event to calendar.';
      });
    }
  }

  DateTime? _parseDateTime(
    String dateStr,
    String timeStr,
  ) {
    const months = {
      'Jan': 1,
      'Feb': 2,
      'Mar': 3,
      'Apr': 4,
      'May': 5,
      'Jun': 6,
      'Jul': 7,
      'Aug': 8,
      'Sep': 9,
      'Oct': 10,
      'Nov': 11,
      'Dec': 12,
    };

    final dateParts = dateStr.split('-');

    if (dateParts.length != 3) return null;

    final day = int.tryParse(dateParts[0]);
    final month = months[dateParts[1]];
    final year = int.tryParse(dateParts[2]);

    final timeParts = timeStr.split(':');

    if (day == null ||
        month == null ||
        year == null ||
        timeParts.length != 2) {
      return null;
    }

    final hour = int.tryParse(timeParts[0]);
    final minute = int.tryParse(timeParts[1]);

    if (hour == null || minute == null) return null;

    return DateTime(
      year,
      month,
      day,
      hour,
      minute,
    );
  }

  // ---------------------------------------------------------------------------
  // Directions
  // ---------------------------------------------------------------------------

  Future<void> _openDirections() async {
    final station = _ticket?.boardingStation;

    if (station == null || station.trim().isEmpty) {
      if (!mounted) return;

      setState(() {
        _statusMessage = 'No boarding station found.';
      });

      await _speak('No boarding station was found.');
      return;
    }

    final query = Uri.encodeComponent(
      '$station railway station',
    );

    final uri = Uri.parse(
      'https://www.google.com/maps/dir/'
      '?api=1&destination=$query',
    );

    try {
      if (await canLaunchUrl(uri)) {
        await launchUrl(
          uri,
          mode: LaunchMode.externalApplication,
        );
      } else {
        if (!mounted) return;

        setState(() {
          _statusMessage = 'Could not open Maps.';
        });
      }
    } catch (_) {
      if (!mounted) return;

      setState(() {
        _statusMessage = 'Could not open Maps.';
      });
    }
  }

  // ---------------------------------------------------------------------------
  // SMART LIVE STATUS (Online eRail API with SMS 139 Fallback)
  // ---------------------------------------------------------------------------

  Future<void> _checkLiveStatusSmart() async {
    final trainNum = _ticket?.trainNumber;
    if (trainNum == null || trainNum.trim().isEmpty) {
      if (!mounted) return;
      setState(() {
        _statusMessage = 'No train number found in the ticket.';
      });
      await _speak('No train number was found in the ticket.');
      return;
    }

    if (_busy) return;

    final apiKey = await ErailService.getApiKey();
    if (apiKey.isNotEmpty) {
      setState(() {
        _busy = true;
        _statusMessage = 'Checking train $trainNum status online...';
      });
      await _speak('Checking train ${trainNum.trim()} status online.');

      final liveStatus = await ErailService.fetchLiveStatus(trainNum);
      if (liveStatus != null) {
        if (!mounted) return;
        setState(() {
          _busy = false;
          _statusMessage = liveStatus.summaryText;
        });
        await _speak(liveStatus.summaryText);
        return;
      }
      debugPrint('[RAILYNX] Online status unavailable, falling back to SMS 139');
      if (mounted) {
        setState(() {
          _busy = false;
        });
      }
    }

    // Fallback directly to SMS 139
    await _trackViaSms();
  }

  // ---------------------------------------------------------------------------
  // DIRECT SMS TRACKING
  // ---------------------------------------------------------------------------

  Future<void> _trackViaSms() async {
    final trainNum = _ticket?.trainNumber;

    if (trainNum == null ||
        trainNum.trim().isEmpty) {
      if (!mounted) return;

      setState(() {
        _statusMessage =
            'No train number found in the ticket.';
      });

      await _speak(
        'No train number was found in the ticket.',
      );
      return;
    }

    if (_busy) return;

    setState(() {
      _busy = true;
      _statusMessage =
          'Preparing train tracking request...';
    });

    await _speak(
      'Sending train ${trainNum.trim()} status request to 139.',
    );

    try {
      final permissionStatus =
          await Permission.sms.request();

      if (!permissionStatus.isGranted) {
        if (!mounted) return;

        setState(() {
          _statusMessage =
              'SMS permission is required to track the train.';
        });

        await _speak(
          'SMS permission is required to track the train.',
        );
        return;
      }

      if (!mounted) return;

      setState(() {
        _statusMessage =
            'Sending tracking request...';
      });

      final sentAtMs = DateTime.now().millisecondsSinceEpoch;

      final result =
          await _smsChannel.invokeMethod<bool>(
        'sendSms',
        {
          'phone': '139',
          'message': 'SPOT ${trainNum.trim()}',
        },
      );

      if (!mounted) return;

      if (result == true) {
        setState(() {
          _statusMessage =
              'Tracking request sent. Waiting for 139 reply...';
        });

        _waitForReply(trainNum.trim(), sentAtMs);

        await _speak(
          'Tracking request sent. Waiting for the train status reply.',
        );
      } else {
        setState(() {
          _statusMessage =
              'Could not send the tracking request.';
        });
        await _speak(
          'Could not send the tracking request.',
        );
      }
    } on PlatformException catch (e) {
      if (!mounted) return;

      setState(() {
        if (e.code == 'NO_SMS_SERVICE') {
          _statusMessage =
              'SMS service is not available on this device.';
        } else if (e.code == 'SMS_FAILED') {
          _statusMessage =
              'The tracking SMS could not be sent.';
        } else {
          _statusMessage =
              'Could not send tracking request.';
        }
      });

      await _speak(_statusMessage!);
    } catch (_) {
      if (!mounted) return;

      setState(() {
        _statusMessage =
            'Could not send tracking request.';
      });

      await _speak(
        'Could not send the tracking request.',
      );
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
        });
      }
    }
  }

  // ---------------------------------------------------------------------------
  // 139 REPLY: wait for it, show it, read it out loud
  // ---------------------------------------------------------------------------
  // The native SmsReplyReceiver stores the "TRAIN RUNNING STATUS" reply in
  // shared_preferences. We poll for one that (a) arrived AFTER we sent the
  // request and (b) is for OUR train, so old replies and other trains' replies
  // are never read out as if they were the answer.

  void _waitForReply(String trainNum, int sentAtMs) {
    _replyTimer?.cancel();

    var elapsedSeconds = 0;
    var handled = false;
    const pollEvery = Duration(seconds: 2);
    const giveUpAfterSeconds = 120;

    _replyTimer = Timer.periodic(pollEvery, (timer) async {
      if (handled) return;
      elapsedSeconds += pollEvery.inSeconds;

      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.reload(); // pick up what native code wrote

        final body = prefs.getString('railynx_last_reply');
        final ts =
            int.tryParse(prefs.getString('railynx_last_reply_ts') ?? '') ?? 0;

        if (body != null && ts >= sentAtMs) {
          final status = LiveStatusParser.parse(body);
          if (status != null && status.trainNumber == trainNum) {
            handled = true;
            timer.cancel();
            await _presentLiveStatus(status);
            return;
          }
        }
      } catch (_) {}

      if (elapsedSeconds >= giveUpAfterSeconds && !handled) {
        handled = true;
        timer.cancel();
        if (!mounted) return;
        setState(() {
          _statusMessage =
              'No reply from 139 yet. Please try again in a minute.';
        });
        await _speak('No reply from 139 yet. Please try again in a minute.');
      }
    });
  }

  Future<void> _presentLiveStatus(TrainLiveStatus status) async {
    final text = LiveStatusParser.describe(
      status,
      ticketDate: _ticket?.startDate,
    );

    if (!mounted) return;

    setState(() {
      _statusMessage = text; // visible in the status banner
    });

    await _speak(text);
  }

  // ---------------------------------------------------------------------------
  // Share
  // ---------------------------------------------------------------------------

  Future<void> _shareTicketSummary() async {
    final t = _ticket;
    if (t == null) return;

    final summary =
        "Train ${t.trainNumber ?? ''} "
        "${t.trainName ?? ''}\n"
        "PNR: ${t.pnr ?? 'N/A'}\n"
        "Coach: ${t.coach ?? 'N/A'}  "
        "Berth: ${t.berth ?? 'N/A'}\n"
        "From: ${t.boardingStation ?? 'N/A'} "
        "(${t.boardingCode ?? 'N/A'})\n"
        "To: ${t.toStation ?? 'N/A'} "
        "(${t.toCode ?? 'N/A'})\n"
        "Departure: ${t.departureTime ?? 'N/A'} "
        "on ${t.startDate ?? 'N/A'}";

    await SharePlus.instance.share(ShareParams(text: summary));
  }

  @override
  Widget build(BuildContext context) {
    final t = _ticket;

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 20,
        title: const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('RAILYNX'),
            SizedBox(height: 2),
            Text(
              'Your journey',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: Color(0xFF8EA0AA),
              ),
            ),
          ],
        ),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
          children: [
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    icon: const Icon(Icons.document_scanner_rounded),
                    label: const Text('Scan ticket'),
                    onPressed: _busy ? null : _scanWithCamera,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton.icon(
                    icon: const Icon(Icons.upload_file_rounded),
                    label: const Text('PDF'),
                    onPressed: _busy ? null : _uploadPdf,
                  ),
                ),
              ],
            ),

            if (_busy) ...[
              const SizedBox(height: 22),
              const LinearProgressIndicator(),
            ],

            if (_statusMessage != null) ...[
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.all(15),
                decoration: BoxDecoration(
                  color: const Color(0xFF111920),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: const Color(0xFF23313B)),
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.info_outline_rounded,
                      color: Color(0xFF7DE7FF),
                    ),
                    const SizedBox(width: 10),
                    Expanded(child: Text(_statusMessage!)),
                  ],
                ),
              ),
            ],

            if (t == null) ...[
              const SizedBox(height: 28),
              Container(
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                  color: const Color(0xFF111920),
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(color: const Color(0xFF23313B)),
                ),
                child: const Column(
                  children: [
                    Icon(
                      Icons.confirmation_number_outlined,
                      size: 42,
                      color: Color(0xFF45E0A3),
                    ),
                    SizedBox(height: 14),
                    Text(
                      'Add your railway ticket',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                      ),
                      textAlign: TextAlign.center,
                    ),
                    SizedBox(height: 8),
                    Text(
                      'Scan the ticket with your camera or select a PDF. '
                      'RAILYNX will keep only the journey details you need.',
                      style: TextStyle(
                        color: Color(0xFF9EADB5),
                        height: 1.45,
                      ),
                      textAlign: TextAlign.center,
                    ),
                  ],
                ),
              ),
            ] else ...[
              const SizedBox(height: 20),

              Container(
                padding: const EdgeInsets.all(22),
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      Color(0xFF16231F),
                      Color(0xFF101A18),
                    ],
                  ),
                  borderRadius: BorderRadius.circular(28),
                  border: Border.all(color: const Color(0xFF24483B)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'TRAIN',
                      style: TextStyle(
                        fontSize: 11,
                        letterSpacing: 1.6,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF8EA79C),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      t.trainNumber ?? '-',
                      style: const TextStyle(
                        fontSize: 34,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    if ((t.trainName ?? '').trim().isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        t.trainName!,
                        style: const TextStyle(
                          fontSize: 15,
                          color: Color(0xFFB4C0C6),
                        ),
                      ),
                    ],
                    const SizedBox(height: 20),
                    Row(
                      children: [
                        Expanded(
                          child: _JourneyPoint(
                            label: 'FROM',
                            value: t.boardingCode ?? t.boardingStation ?? '-',
                            subtitle: t.boardingCode != null
                                ? t.boardingStation
                                : null,
                          ),
                        ),
                        const Padding(
                          padding: EdgeInsets.symmetric(horizontal: 8),
                          child: Icon(
                            Icons.arrow_forward_rounded,
                            color: Color(0xFF45E0A3),
                          ),
                        ),
                        Expanded(
                          child: _JourneyPoint(
                            label: 'TO',
                            value: t.toCode ?? t.toStation ?? '-',
                            subtitle: t.toCode != null ? t.toStation : null,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 12),

              Row(
                children: [
                  Expanded(
                    child: _InfoTile(
                      icon: Icons.schedule_rounded,
                      label: 'DEPARTURE',
                      value: '${t.departureTime ?? 'â€”'}\n${t.startDate ?? 'â€”'}',
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _InfoTile(
                      icon: Icons.event_seat_rounded,
                      label: 'SEAT',
                      value:
                          'Coach ${t.coach ?? 'â€”'}\nBerth ${t.berth ?? 'â€”'}',
                    ),
                  ),
                ],
              ),

              if ((t.pnr ?? '').isNotEmpty) ...[
                const SizedBox(height: 10),
                _InfoTile(
                  icon: Icons.confirmation_number_outlined,
                  label: 'PNR',
                  value: t.pnr!,
                ),
              ],

              const SizedBox(height: 18),

              const Text(
                'ACTIONS',
                style: TextStyle(
                  fontSize: 11,
                  letterSpacing: 1.6,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFF7F919B),
                ),
              ),
              const SizedBox(height: 10),

              FilledButton.icon(
                icon: const Icon(Icons.notifications_active_rounded),
                label: const Text('Check train status'),
                onPressed: _busy ? null : _checkLiveStatusSmart,
              ),
              const SizedBox(height: 10),

              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.directions_rounded),
                      label: const Text('Directions'),
                      onPressed: _busy ? null : _openDirections,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.calendar_today_rounded),
                      label: const Text('Calendar'),
                      onPressed: _busy ? null : _addToCalendar,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),

              OutlinedButton.icon(
                icon: const Icon(Icons.share_rounded),
                label: const Text('Share journey'),
                onPressed: _busy ? null : _shareTicketSummary,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _JourneyPoint extends StatelessWidget {
  final String label;
  final String value;
  final String? subtitle;

  const _JourneyPoint({
    required this.label,
    required this.value,
    this.subtitle,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(
            fontSize: 10,
            letterSpacing: 1.3,
            fontWeight: FontWeight.w800,
            color: Color(0xFF7F919B),
          ),
        ),
        const SizedBox(height: 5),
        Text(
          value,
          style: const TextStyle(
            fontSize: 21,
            fontWeight: FontWeight.w800,
          ),
        ),
        if (subtitle != null && subtitle!.trim().isNotEmpty)
          Text(
            subtitle!,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 12,
              color: Color(0xFF9EADB5),
            ),
          ),
      ],
    );
  }
}

class _InfoTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;

  const _InfoTile({
    required this.icon,
    required this.label,
    required this.value,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFF111920),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFF23313B)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: const Color(0xFF45E0A3), size: 21),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: const TextStyle(
                    fontSize: 9,
                    letterSpacing: 1.1,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF71838D),
                  ),
                ),
                const SizedBox(height: 5),
                Text(
                  value,
                  style: const TextStyle(
                    fontSize: 14,
                    height: 1.35,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
// =============================================================================
// CAMERA CAPTURE SCREEN
// =============================================================================

class _CameraCaptureScreen extends StatefulWidget {
  final CameraDescription camera;

  const _CameraCaptureScreen({
    required this.camera,
  });

  @override
  State<_CameraCaptureScreen> createState() =>
      _CameraCaptureScreenState();
}

class _CameraCaptureScreenState
    extends State<_CameraCaptureScreen> {
  late CameraController _controller;
  late Future<void> _initFuture;

  @override
  void initState() {
    super.initState();

    _controller = CameraController(
      widget.camera,
      ResolutionPreset.high,
      enableAudio: false,
    );

    _initFuture = _controller.initialize();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _capture() async {
    try {
      await _initFuture;

      final file =
          await _controller.takePicture();

      if (mounted) {
        Navigator.of(context).pop(file.path);
      }
    } catch (_) {
      if (mounted) {
        Navigator.of(context).pop();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Place full ticket inside guide'),
      ),
      body: FutureBuilder<void>(
        future: _initFuture,
        builder: (context, snapshot) {
          if (snapshot.connectionState !=
              ConnectionState.done) {
            return const Center(
              child: CircularProgressIndicator(),
            );
          }

          return Stack(
            fit: StackFit.expand,
            children: [
              CameraPreview(_controller),
              IgnorePointer(
                child: CustomPaint(
                  painter: _TicketGuidePainter(),
                ),
              ),
              Positioned(
                left: 24,
                right: 24,
                bottom: 28,
                child: Column(
                  children: [
                    const Text(
                      'Keep the entire ticket inside the rectangle',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                        shadows: [
                          Shadow(
                            blurRadius: 4,
                            offset: Offset(0, 1),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    FloatingActionButton.large(
                      onPressed: _capture,
                      child: const Icon(Icons.camera),
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _TicketGuidePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.black.withValues(alpha: 0.48);

    final rect = Rect.fromLTWH(
      size.width * 0.05,
      size.height * 0.11,
      size.width * 0.90,
      size.height * 0.78,
    );

    final full = Path()..addRect(Offset.zero & size);
    final hole = Path()..addRRect(
      RRect.fromRectAndRadius(
        rect,
        const Radius.circular(14),
      ),
    );

    canvas.drawPath(
      Path.combine(
        PathOperation.difference,
        full,
        hole,
      ),
      paint,
    );

    final border = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3;

    canvas.drawRRect(
      RRect.fromRectAndRadius(
        rect,
        const Radius.circular(14),
      ),
      border,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) =>
      false;
}








