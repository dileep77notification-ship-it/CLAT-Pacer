// ============================================================================
// ACTIVITY MODELS
// History the Parent Dashboard needs that the app did not keep before:
//
//   - SprintSession: one row per Daily Sprint passage answered. Before this,
//     StorageService only kept running totals (streak, words, average WPM,
//     session count), so there was no per-day history and the sprint's
//     question score was never saved at all.
//
// App foreground time is kept by UsageTrackerService as a per-day map
// (date -> seconds), not as a model list, since that is all the dashboard
// needs and it stays small no matter how long the app is used.
// ============================================================================

class SprintSession {
  final String dateIso; // yyyy-MM-dd, device local date
  final int wpm;
  final int wordsRead;
  final int score;
  final int total;

  /// Reading time plus question time for this passage.
  final int durationSeconds;

  const SprintSession({
    required this.dateIso,
    required this.wpm,
    required this.wordsRead,
    required this.score,
    required this.total,
    required this.durationSeconds,
  });

  Map<String, dynamic> toJson() => {
        'date': dateIso,
        'wpm': wpm,
        'words': wordsRead,
        'score': score,
        'total': total,
        'duration_seconds': durationSeconds,
      };

  factory SprintSession.fromJson(Map<String, dynamic> json) => SprintSession(
        dateIso: json['date'] as String,
        wpm: (json['wpm'] as num?)?.toInt() ?? 0,
        wordsRead: (json['words'] as num?)?.toInt() ?? 0,
        score: (json['score'] as num?)?.toInt() ?? 0,
        total: (json['total'] as num?)?.toInt() ?? 0,
        durationSeconds: (json['duration_seconds'] as num?)?.toInt() ?? 0,
      );
}

/// yyyy-MM-dd for [d] in its own (local) time zone. Matches the format every
/// other stored record already uses.
String dateKey(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-'
    '${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';
