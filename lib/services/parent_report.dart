// ============================================================================
// PARENT REPORT
// Pure aggregation (no Flutter, no storage) that turns the raw on-device logs
// into the numbers the Parent Dashboard shows. Kept free of I/O so it is unit
// tested directly and can be reused unchanged by a hosted web dashboard that
// reads the same records from a synced copy.
//
// Inputs and where they come from:
//   usage         UsageTrackerService   foreground seconds / opens per day
//   quizzes       QuizStorageService    section practice (10-Q sets, drills)
//   mocks         MockStorageService    full / half mock tests
//   sprints       SprintHistoryService  Daily Sprint passages
//   topics        TopicPerformanceService per-question topic outcomes
//   streak        StorageService        current Daily Sprint streak
//
// "Range" is the last N calendar days including today (7, 30), or all time.
// ============================================================================

import '../models/activity_models.dart';
import '../models/mock_models.dart';
import '../models/quiz_models.dart';
import '../models/topic_performance_models.dart';
import 'usage_tracker_service.dart' show UsageSnapshot;

enum ReportRange {
  week(7, 'Last 7 days', '7 days'),
  month(30, 'Last 30 days', '30 days'),
  all(null, 'All time', 'All time');

  final int? days;
  final String label;
  final String shortLabel;
  const ReportRange(this.days, this.label, this.shortLabel);
}

const Map<String, String> kSectionLabels = {
  QuizSection.legalReasoning: 'Legal Reasoning',
  QuizSection.gkCurrentAffairs: 'GK / Current Affairs',
  QuizSection.logicalReasoning: 'Logical Reasoning',
  QuizSection.quant: 'Quantitative',
  QuizSection.english: 'English & RC',
};

String sectionLabel(String section) =>
    kSectionLabels[section] ??
    section
        .split('_')
        .map((w) => w.isEmpty ? w : '${w[0].toUpperCase()}${w.substring(1)}')
        .join(' ');

String topicLabel(String topic) {
  final s = topic.replaceAll('_', ' ').trim();
  return s.isEmpty ? s : '${s[0].toUpperCase()}${s.substring(1)}';
}

class DayUsage {
  final DateTime day;
  final int seconds;
  final bool practised; // any quiz / mock / sprint that day
  const DayUsage(this.day, this.seconds, this.practised);
}

class SectionScore {
  final String section;
  final int answered;
  final int correct;
  const SectionScore(this.section, this.answered, this.correct);
  double get accuracy => answered == 0 ? 0 : correct / answered;
  String get label => sectionLabel(section);
}

class MockSummary {
  final String dateIso;
  final double net;
  final double max;
  final int durationSeconds;
  const MockSummary(this.dateIso, this.net, this.max, this.durationSeconds);
  double get percent => max == 0 ? 0 : net / max;
}

enum ActivityKind { quiz, mock, sprint }

class ActivityItem {
  final ActivityKind kind;
  final String dateIso;
  final String title;
  final String detail;
  final double? percent; // score as 0..1 where it makes sense
  const ActivityItem(
      this.kind, this.dateIso, this.title, this.detail, this.percent);
}

class ParentReport {
  final ReportRange range;
  final DateTime today;

  // Usage
  final int appSeconds;
  final int? previousAppSeconds; // same-length window just before, if finite
  final int appOpens;
  final int practiceSeconds;
  final int activeDays;
  final int? rangeDays; // days in window (null = all time, see daysCovered)
  final int daysCovered; // days from first record (or window start) to today
  final List<DayUsage> chartDays;
  final String? trackingSince;
  final String? lastActive;
  final int streak;

  // Scores
  final int questionsAnswered;
  final int questionsCorrect;
  final double? previousAccuracy;
  final List<SectionScore> sections;
  final List<MockSummary> mocks; // oldest -> newest, within range
  final int sprintCount;
  final double? sprintAvgWpm;
  final double? sprintAccuracy;
  final int quizCount;
  final List<TopicStats> weakTopics;
  final List<TopicStats> strongTopics;
  final List<ActivityItem> recent;

  const ParentReport({
    required this.range,
    required this.today,
    required this.appSeconds,
    required this.previousAppSeconds,
    required this.appOpens,
    required this.practiceSeconds,
    required this.activeDays,
    required this.rangeDays,
    required this.daysCovered,
    required this.chartDays,
    required this.trackingSince,
    required this.lastActive,
    required this.streak,
    required this.questionsAnswered,
    required this.questionsCorrect,
    required this.previousAccuracy,
    required this.sections,
    required this.mocks,
    required this.sprintCount,
    required this.sprintAvgWpm,
    required this.sprintAccuracy,
    required this.quizCount,
    required this.weakTopics,
    required this.strongTopics,
    required this.recent,
  });

  double? get accuracy =>
      questionsAnswered == 0 ? null : questionsCorrect / questionsAnswered;

  bool get hasAnyActivity =>
      appSeconds > 0 || questionsAnswered > 0 || sprintCount > 0;

  MockSummary? get latestMock => mocks.isEmpty ? null : mocks.last;
  MockSummary? get bestMock => mocks.isEmpty
      ? null
      : mocks.reduce((a, b) => b.percent > a.percent ? b : a);

  /// Change in percentage points between the latest mock and the one before.
  double? get mockChange => mocks.length < 2
      ? null
      : (mocks.last.percent - mocks[mocks.length - 2].percent) * 100;

  /// Average minutes in the app per day over the window.
  double get avgMinutesPerDay =>
      daysCovered == 0 ? 0 : appSeconds / 60 / daysCovered;

  static ParentReport build({
    required ReportRange range,
    required DateTime now,
    required UsageSnapshot usage,
    required List<QuizAttempt> quizzes,
    required List<MockAttempt> mocks,
    required List<SprintSession> sprints,
    required List<TopicRecord> topics,
    required int streak,
  }) {
    final today = DateTime(now.year, now.month, now.day);
    final todayKey = dateKey(today);

    // Window [startKey, todayKey] inclusive; all-time starts at the earliest
    // record we have.
    final allDates = <String>[
      ...usage.dailySeconds.keys,
      ...quizzes.map((q) => q.dateIso),
      ...mocks.map((m) => m.dateIso),
      ...sprints.map((s) => s.dateIso),
    ]..sort();
    final String startKey;
    final String? prevStartKey;
    if (range.days != null) {
      final start = DateTime(today.year, today.month, today.day - range.days! + 1);
      startKey = dateKey(start);
      prevStartKey = dateKey(
          DateTime(start.year, start.month, start.day - range.days!));
    } else {
      startKey = allDates.isEmpty ? todayKey : allDates.first;
      prevStartKey = null;
    }
    bool inRange(String d) =>
        d.compareTo(startKey) >= 0 && d.compareTo(todayKey) <= 0;
    bool inPrev(String d) =>
        prevStartKey != null &&
        d.compareTo(prevStartKey) >= 0 &&
        d.compareTo(startKey) < 0;

    final q = quizzes.where((a) => inRange(a.dateIso)).toList();
    final m = mocks.where((a) => inRange(a.dateIso)).toList();
    final s = sprints.where((a) => inRange(a.dateIso)).toList();
    final t = topics.where((a) => inRange(a.dateIso)).toList();

    // ---- Usage ---------------------------------------------------------
    int sumSeconds(bool Function(String) pred) => usage.dailySeconds.entries
        .where((e) => pred(e.key))
        .fold<int>(0, (sum, e) => sum + e.value);
    final appSeconds = sumSeconds(inRange);
    final previousAppSeconds = prevStartKey == null ? null : sumSeconds(inPrev);
    final appOpens = usage.dailyOpens.entries
        .where((e) => inRange(e.key))
        .fold<int>(0, (sum, e) => sum + e.value);
    final practiceSeconds = q.fold<int>(0, (a, x) => a + x.durationSeconds) +
        m.fold<int>(0, (a, x) => a + x.durationSeconds) +
        s.fold<int>(0, (a, x) => a + x.durationSeconds);

    final practisedDays = <String>{
      ...q.map((x) => x.dateIso),
      ...m.map((x) => x.dateIso),
      ...s.map((x) => x.dateIso),
    };
    // A day counts as active with a minute in the app or any practice.
    final activeDaySet = <String>{
      ...practisedDays,
      ...usage.dailySeconds.entries
          .where((e) => inRange(e.key) && e.value >= 60)
          .map((e) => e.key),
    };

    final startDate = DateTime.parse(startKey);
    final daysCovered = today.difference(startDate).inDays + 1;

    // Chart: the window's days, but never more than 30 bars.
    final chartLen = daysCovered.clamp(1, 30);
    final chartDays = <DayUsage>[
      for (var i = chartLen - 1; i >= 0; i--)
        () {
          final d = DateTime(today.year, today.month, today.day - i);
          final k = dateKey(d);
          return DayUsage(d, usage.dailySeconds[k] ?? 0,
              practisedDays.contains(k));
        }(),
    ];

    final everyActivityDate = <String>[
      ...usage.dailySeconds.entries.where((e) => e.value > 0).map((e) => e.key),
      ...quizzes.map((x) => x.dateIso),
      ...mocks.map((x) => x.dateIso),
      ...sprints.map((x) => x.dateIso),
    ]..sort();

    // ---- Scores --------------------------------------------------------
    final bySection = <String, List<int>>{}; // section -> [answered, correct]
    void addSection(String sec, int answered, int correct) {
      final v = bySection.putIfAbsent(sec, () => [0, 0]);
      v[0] += answered;
      v[1] += correct;
    }

    for (final a in q) {
      addSection(a.section, a.total, a.score);
    }
    for (final a in m) {
      for (final r in a.sections) {
        addSection(r.section, r.correct + r.wrong, r.correct);
      }
    }
    final sections = bySection.entries
        .map((e) => SectionScore(e.key, e.value[0], e.value[1]))
        .where((x) => x.answered > 0)
        .toList()
      ..sort((a, b) {
        final ia = kSectionLabels.keys.toList().indexOf(a.section);
        final ib = kSectionLabels.keys.toList().indexOf(b.section);
        return (ia < 0 ? 99 : ia).compareTo(ib < 0 ? 99 : ib);
      });

    final sprintAnswered = s.fold<int>(0, (a, x) => a + x.total);
    final sprintCorrect = s.fold<int>(0, (a, x) => a + x.score);
    final sectionAnswered = sections.fold<int>(0, (a, x) => a + x.answered);
    final sectionCorrect = sections.fold<int>(0, (a, x) => a + x.correct);
    final answered = sectionAnswered + sprintAnswered;
    final correct = sectionCorrect + sprintCorrect;

    double? previousAccuracy;
    if (prevStartKey != null) {
      var pa = 0, pc = 0;
      for (final a in quizzes.where((x) => inPrev(x.dateIso))) {
        pa += a.total;
        pc += a.score;
      }
      for (final a in mocks.where((x) => inPrev(x.dateIso))) {
        pa += a.overallCorrect + a.overallWrong;
        pc += a.overallCorrect;
      }
      for (final a in sprints.where((x) => inPrev(x.dateIso))) {
        pa += a.total;
        pc += a.score;
      }
      previousAccuracy = pa == 0 ? null : pc / pa;
    }

    final mockSummaries = m
        .map((a) => MockSummary(a.dateIso, a.overallNetScore,
            a.overallMaxScore, a.durationSeconds))
        .toList();
    // Stable sort by date keeps same-day mocks in the order they were saved.
    _stableSortBy(mockSummaries, (x) => x.dateIso);

    final wpms = s.where((x) => x.wpm > 0).map((x) => x.wpm).toList();

    // ---- Topics --------------------------------------------------------
    final buckets = <String, List<TopicRecord>>{};
    for (final r in t) {
      buckets.putIfAbsent('${r.section}::${r.topic}', () => []).add(r);
    }
    final topicStats = buckets.values
        .map((recs) => TopicStats(
              section: recs.first.section,
              topic: recs.first.topic,
              attempts: recs.length,
              correct: recs.where((r) => r.correct).length,
            ))
        .where((x) => x.attempts >= 3)
        .toList();
    final weak = [...topicStats]
      ..sort((a, b) {
        final c = a.accuracy.compareTo(b.accuracy);
        return c != 0 ? c : b.attempts.compareTo(a.attempts);
      });
    final strong = [...topicStats]
      ..sort((a, b) {
        final c = b.accuracy.compareTo(a.accuracy);
        return c != 0 ? c : b.attempts.compareTo(a.attempts);
      });

    // ---- Recent activity (newest first) --------------------------------
    // Records carry a date but no time, so within a day each kind keeps the
    // order it was saved in (later = more recent); across kinds the order
    // within one day is arbitrary but stable.
    final items = <(String, int, ActivityItem)>[];
    var seq = 0;
    for (final a in quizzes) {
      items.add((
        a.dateIso,
        seq++,
        ActivityItem(
          ActivityKind.quiz,
          a.dateIso,
          '${sectionLabel(a.section)} practice',
          '${a.score}/${a.total} correct · ${formatDuration(a.durationSeconds)}',
          a.total == 0 ? null : a.score / a.total,
        )
      ));
    }
    for (final a in mocks) {
      items.add((
        a.dateIso,
        seq++,
        ActivityItem(
          ActivityKind.mock,
          a.dateIso,
          a.totalQuestions >= 100 ? 'Full mock test' : 'Half mock test',
          '${formatScore(a.overallNetScore)}/${a.totalQuestions} net · '
              '${a.overallCorrect} right, ${a.overallWrong} wrong',
          a.overallMaxScore == 0
              ? null
              : a.overallNetScore / a.overallMaxScore,
        )
      ));
    }
    for (final a in sprints) {
      items.add((
        a.dateIso,
        seq++,
        ActivityItem(
          ActivityKind.sprint,
          a.dateIso,
          'Daily Sprint passage',
          '${a.score}/${a.total} correct · ${a.wpm} WPM',
          a.total == 0 ? null : a.score / a.total,
        )
      ));
    }
    items.sort((a, b) {
      final c = b.$1.compareTo(a.$1);
      return c != 0 ? c : b.$2.compareTo(a.$2);
    });

    return ParentReport(
      range: range,
      today: today,
      appSeconds: appSeconds,
      previousAppSeconds: previousAppSeconds,
      appOpens: appOpens,
      practiceSeconds: practiceSeconds,
      activeDays: activeDaySet.length,
      rangeDays: range.days,
      daysCovered: daysCovered,
      chartDays: chartDays,
      trackingSince: usage.trackingSince,
      lastActive: everyActivityDate.isEmpty ? null : everyActivityDate.last,
      streak: streak,
      questionsAnswered: answered,
      questionsCorrect: correct,
      previousAccuracy: previousAccuracy,
      sections: sections,
      mocks: mockSummaries,
      sprintCount: s.length,
      sprintAvgWpm:
          wpms.isEmpty ? null : wpms.reduce((a, b) => a + b) / wpms.length,
      sprintAccuracy:
          sprintAnswered == 0 ? null : sprintCorrect / sprintAnswered,
      quizCount: q.length,
      weakTopics: weak.where((x) => x.accuracy < 0.7).take(3).toList(),
      strongTopics: strong.where((x) => x.accuracy >= 0.7).take(3).toList(),
      recent: items.take(10).map((e) => e.$3).toList(),
    );
  }

  /// Plain-text summary for pasting into WhatsApp / SMS / email.
  String toShareText({String studentName = 'Student'}) {
    final b = StringBuffer()
      ..writeln('CLAT Pacer report: ${range.label} (to ${formatDate(dateKey(today))})')
      ..writeln()
      ..writeln('Time in app: ${formatDuration(appSeconds)}'
          ' (avg ${formatDuration((avgMinutesPerDay * 60).round())}/day)')
      ..writeln('Focused practice: ${formatDuration(practiceSeconds)}')
      ..writeln('Active days: $activeDays of $daysCovered')
      ..writeln('Daily Sprint streak: $streak day${streak == 1 ? '' : 's'}');
    if (lastActive != null) {
      b.writeln('Last active: ${formatDate(lastActive!)}');
    }
    b.writeln();
    if (questionsAnswered > 0) {
      b.writeln('Questions answered: $questionsAnswered, '
          '${formatPercent(accuracy!)} correct');
    } else {
      b.writeln('No questions answered in this period.');
    }
    for (final sec in sections) {
      b.writeln('- ${sec.label}: ${formatPercent(sec.accuracy)} '
          '(${sec.correct}/${sec.answered})');
    }
    if (mocks.isNotEmpty) {
      final l = latestMock!, best = bestMock!;
      b.writeln();
      b.writeln('Mock tests: ${mocks.length}');
      b.writeln('- Latest: ${formatScore(l.net)}/${formatScore(l.max)} '
          '(${formatPercent(l.percent)}) on ${formatDate(l.dateIso)}');
      b.writeln('- Best: ${formatScore(best.net)}/${formatScore(best.max)} '
          '(${formatPercent(best.percent)})');
    }
    if (sprintCount > 0) {
      b.writeln();
      b.writeln('Daily Sprint passages: $sprintCount'
          '${sprintAvgWpm != null ? ', avg ${sprintAvgWpm!.round()} WPM' : ''}'
          '${sprintAccuracy != null ? ', ${formatPercent(sprintAccuracy!)} correct' : ''}');
    }
    if (weakTopics.isNotEmpty) {
      b.writeln();
      b.writeln('Needs work: ${weakTopics.map((x) => '${topicLabel(x.topic)} '
          '(${formatPercent(x.accuracy)})').join(', ')}');
    }
    return b.toString().trimRight();
  }
}

void _stableSortBy<T>(List<T> list, String Function(T) key) {
  final indexed = list.asMap().entries.toList()
    ..sort((a, b) {
      final c = key(a.value).compareTo(key(b.value));
      return c != 0 ? c : a.key.compareTo(b.key);
    });
  list
    ..clear()
    ..addAll(indexed.map((e) => e.value));
}

// ---- Formatting -----------------------------------------------------------

String formatDuration(int seconds) {
  if (seconds < 60) return seconds <= 0 ? '0m' : '<1m';
  final h = seconds ~/ 3600;
  final m = (seconds % 3600) ~/ 60;
  if (h == 0) return '${m}m';
  return m == 0 ? '${h}h' : '${h}h ${m}m';
}

String formatPercent(double v) => '${(v * 100).round()}%';

String formatScore(double v) =>
    v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(2)
        .replaceFirst(RegExp(r'0+$'), '');

const _months = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'
];

String formatDate(String iso) {
  final d = DateTime.tryParse(iso);
  if (d == null) return iso;
  return '${d.day} ${_months[d.month - 1]} ${d.year}';
}

String formatShortDate(String iso) {
  final d = DateTime.tryParse(iso);
  if (d == null) return iso;
  return '${d.day} ${_months[d.month - 1]}';
}
