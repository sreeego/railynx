// Parses the reply from Indian Railways' "SPOT <train number>" SMS service (139)
// and turns it into a sentence that is good to READ and to SPEAK.
//
// Real reply shape (one message per train; the list is the last ~5 runs,
// newest first, one line per run start date):
//   TRAIN RUNNING STATUS FOR 12076 - CLT JANSHATABDI
//   Start Date : 03-Oct-2026 - Yet to start from its source.
//   Start Date : 02-Oct-2026 - Departed from TIRUNNAVAYA(TUA) at 12:15 02-Oct.
//   Start Date : 01-Oct-2026 - Arrived at KOZHIKKODE(CLT) at 12:58 01-Oct (On Time).
//   Please call 139 for any assistance.
//
// The run that matters is the one whose Start Date equals the ticket's travel
// date. If the ticket date isn't in the list, we say so and read the latest
// run instead of silently reading a different day's status as if it were yours.

class TrainRun {
  final String startDate; // as printed, e.g. 03-Oct-2026
  final String statusText; // raw, e.g. "Departed from TIRUNNAVAYA(TUA) at 12:15 02-Oct."
  TrainRun(this.startDate, this.statusText);
}

class TrainLiveStatus {
  final String trainNumber;
  final String trainName;
  final List<TrainRun> runs;
  TrainLiveStatus(this.trainNumber, this.trainName, this.runs);

  TrainRun? get latest => runs.isEmpty ? null : runs.first;

  TrainRun? runForDate(String? ticketDate) {
    if (ticketDate == null) return null;
    final want = LiveStatusParser._normDate(ticketDate);
    if (want == null) return null;
    for (final r in runs) {
      if (LiveStatusParser._normDate(r.startDate) == want) return r;
    }
    return null;
  }
}

class LiveStatusParser {
  /// Returns null if [sms] is not a train-status reply.
  static TrainLiveStatus? parse(String sms) {
    final h = RegExp(
      r'TRAIN\s+RUNNING\s+STATUS\s+FOR\s+(\d{4,5})\s*-\s*([^\r\n]+)',
      caseSensitive: false,
    ).firstMatch(sms);
    if (h == null) return null;

    // Some messaging stacks flatten newlines, so cut the name at "Start Date".
    final name = h.group(2)!.split(RegExp(r'Start\s*Date', caseSensitive: false)).first.trim();

    final runs = RegExp(
      r'Start\s*Date\s*:\s*(\d{1,2}-[A-Za-z]{3}-\d{4})\s*-\s*(.+?)(?=Start\s*Date\s*:|Please\s+call|$)',
      caseSensitive: false,
      dotAll: true,
    ).allMatches(sms).map((m) => TrainRun(m.group(1)!, m.group(2)!.trim())).toList();

    return TrainLiveStatus(h.group(1)!, name, runs);
  }

  /// The sentence shown in the app and read aloud.
  static String describe(TrainLiveStatus s, {String? ticketDate}) {
    final head = 'Train ${s.trainNumber}, ${_titleCaps(s.trainName)}.';
    final match = s.runForDate(ticketDate);
    final run = match ?? s.latest;
    if (run == null) return '$head No running information was returned.';

    final status = humanize(run.statusText);
    final date = run.startDate.replaceAll('-', ' ');
    if (match != null) {
      return '$head Your run, started $date: $status.';
    }
    return '$head I could not find your travel date in the reply. '
        'Latest run, started $date: $status.';
  }

  static String humanize(String raw) {
    var t = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
    t = t.replaceAll(RegExp(r'[.\s]+$'), '');
    t = t.replaceAll(RegExp(r'\s*\([A-Z]{2,5}\)'), ''); // station codes
    t = t.replaceAllMapped(
      RegExp(r'\(\s*Delay\s*:\s*(\d{1,2}):(\d{2})\s*\)', caseSensitive: false),
      (m) {
        final h = int.parse(m.group(1)!);
        final mi = int.parse(m.group(2)!);
        final p = <String>[
          if (h > 0) '$h hour${h == 1 ? '' : 's'}',
          if (mi > 0) '$mi minute${mi == 1 ? '' : 's'}',
        ];
        return p.isEmpty ? ', on time' : ', delayed by ${p.join(' ')}';
      },
    );
    t = t.replaceAll(RegExp(r'\(\s*On\s*Time\s*\)', caseSensitive: false), ', on time');
    t = t.replaceAllMapped(
      RegExp(r'\b(\d{1,2})-([A-Za-z]{3})\b'),
      (m) => '${m.group(1)} ${m.group(2)}',
    );
    t = t.replaceAll(RegExp(r'\s+,'), ',');
    return _titleCaps(t);
  }

  static String _titleCaps(String s) => s.replaceAllMapped(
        RegExp(r'\b[A-Z]{3,}\b'),
        (m) => m.group(0)![0] + m.group(0)!.substring(1).toLowerCase(),
      );

  static String? _normDate(String d) {
    final p = d.trim().split('-');
    if (p.length != 3) return null;
    final day = int.tryParse(p[0]);
    if (day == null) return null;
    return '$day-${p[1].toLowerCase()}-${p[2]}';
  }
}
