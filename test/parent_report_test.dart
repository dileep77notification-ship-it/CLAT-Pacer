import 'package:flutter_test/flutter_test.dart';

import 'package:clat_pacer/models/activity_models.dart';
import 'package:clat_pacer/models/mock_models.dart';
import 'package:clat_pacer/models/quiz_models.dart';
import 'package:clat_pacer/models/topic_performance_models.dart';
import 'package:clat_pacer/services/parent_report.dart';
import 'package:clat_pacer/services/usage_tracker_service.dart';

void main() {
  final now = DateTime(2026, 11, 28, 20, 30);

  MockAttempt mock(String date, int correct, int wrong, int total) =>
      MockAttempt(
        dateIso: date,
        durationSeconds: 3600,
        totalQuestions: total,
        sections: [
          MockSectionResult(
            section: QuizSection.legalReasoning,
            label: 'Legal Reasoning',
            totalQuestions: total,
            correct: correct,
            wrong: wrong,
            unattempted: total - correct - wrong,
          ),
        ],
      );

  ParentReport build(
    ReportRange range, {
    Map<String, int> seconds = const {},
    Map<String, int> opens = const {},
    String? since,
    List<QuizAttempt> quizzes = const [],
    List<MockAttempt> mocks = const [],
    List<SprintSession> sprints = const [],
    List<TopicRecord> topics = const [],
    int streak = 0,
  }) =>
      ParentReport.build(
        range: range,
        now: now,
        usage: UsageSnapshot(
            dailySeconds: seconds, dailyOpens: opens, trackingSince: since),
        quizzes: quizzes,
        mocks: mocks,
        sprints: sprints,
        topics: topics,
        streak: streak,
      );

  test('empty data gives an empty but valid report', () {
    final r = build(ReportRange.week);
    expect(r.hasAnyActivity, isFalse);
    expect(r.accuracy, isNull);
    expect(r.daysCovered, 7);
    expect(r.chartDays, hasLength(7));
    expect(r.chartDays.last.day, DateTime(2026, 11, 28));
    expect(r.lastActive, isNull);
    expect(r.toShareText(), contains('No questions answered'));
  });

  test('7-day window includes today and the 6 days before, not day 8', () {
    final r = build(ReportRange.week, seconds: {
      '2026-11-28': 600,
      '2026-11-22': 300, // 7th day back (inclusive window start)
      '2026-11-21': 9999, // outside
    }, opens: {
      '2026-11-28': 2,
      '2026-11-21': 5,
    });
    expect(r.appSeconds, 900);
    expect(r.appOpens, 2);
    expect(r.previousAppSeconds, 9999);
    expect(r.activeDays, 2);
    expect(r.avgMinutesPerDay, closeTo(900 / 60 / 7, 1e-9));
  });

  test('a day with under a minute in the app is not active unless practised',
      () {
    final r = build(ReportRange.week, seconds: {
      '2026-11-27': 30,
      '2026-11-26': 30,
    }, quizzes: [
      const QuizAttempt(
          section: QuizSection.quant,
          dateIso: '2026-11-26',
          score: 5,
          total: 10,
          durationSeconds: 400),
    ]);
    expect(r.activeDays, 1);
    expect(r.chartDays.firstWhere((d) => d.day.day == 26).practised, isTrue);
  });

  test('accuracy combines practice, mock (attempted only) and sprint', () {
    final r = build(ReportRange.month, quizzes: [
      const QuizAttempt(
          section: QuizSection.legalReasoning,
          dateIso: '2026-11-20',
          score: 8,
          total: 10,
          durationSeconds: 600),
    ], mocks: [
      // 30 right, 10 wrong, 20 blank -> 40 answered
      mock('2026-11-25', 30, 10, 60),
    ], sprints: [
      const SprintSession(
          dateIso: '2026-11-27',
          wpm: 200,
          wordsRead: 600,
          score: 3,
          total: 5,
          durationSeconds: 420),
    ]);
    expect(r.questionsAnswered, 10 + 40 + 5);
    expect(r.questionsCorrect, 8 + 30 + 3);
    expect(r.sections.single.section, QuizSection.legalReasoning);
    expect(r.sections.single.answered, 50);
    expect(r.sections.single.correct, 38);
    expect(r.practiceSeconds, 600 + 3600 + 420);
    expect(r.sprintAvgWpm, 200);
    expect(r.sprintAccuracy, closeTo(0.6, 1e-9));
  });

  test('mock trend uses negative marking and is ordered oldest to newest', () {
    final r = build(ReportRange.all, mocks: [
      mock('2026-11-20', 40, 20, 120), // 35 / 120
      mock('2026-11-10', 30, 4, 120), // 29 / 120
      mock('2026-11-26', 60, 8, 120), // 58 / 120
    ]);
    expect(r.mocks.map((m) => m.dateIso),
        ['2026-11-10', '2026-11-20', '2026-11-26']);
    expect(r.latestMock!.net, 58);
    expect(r.bestMock!.net, 58);
    expect(r.mockChange, closeTo((58 - 35) / 120 * 100, 1e-9));
    // All-time starts at the earliest record.
    expect(r.daysCovered, 19);
  });

  test('previous-period accuracy compares like with like', () {
    final r = build(ReportRange.week, quizzes: [
      const QuizAttempt(
          section: QuizSection.english,
          dateIso: '2026-11-18', // previous week
          score: 4,
          total: 10,
          durationSeconds: 1),
      const QuizAttempt(
          section: QuizSection.english,
          dateIso: '2026-11-28',
          score: 7,
          total: 10,
          durationSeconds: 1),
    ]);
    expect(r.accuracy, closeTo(0.7, 1e-9));
    expect(r.previousAccuracy, closeTo(0.4, 1e-9));
  });

  test('weak topics need 3+ attempts and are below 70%', () {
    TopicRecord rec(String topic, bool ok) => TopicRecord(
        section: QuizSection.quant,
        topic: topic,
        correct: ok,
        dateIso: '2026-11-27');
    final r = build(ReportRange.week, topics: [
      rec('percentage', false), rec('percentage', false), rec('percentage', true),
      rec('ratio', true), rec('ratio', true), rec('ratio', true),
      rec('interest', false), rec('interest', false), // only 2 attempts
    ]);
    expect(r.weakTopics.map((t) => t.topic), ['percentage']);
    expect(r.strongTopics.map((t) => t.topic), ['ratio']);
  });

  test('recent activity is newest first, same-day in save order', () {
    final r = build(ReportRange.all, quizzes: [
      const QuizAttempt(
          section: QuizSection.quant,
          dateIso: '2026-11-27',
          score: 5,
          total: 10,
          durationSeconds: 300),
      const QuizAttempt(
          section: QuizSection.english,
          dateIso: '2026-11-28',
          score: 6,
          total: 10,
          durationSeconds: 300),
      const QuizAttempt(
          section: QuizSection.gkCurrentAffairs,
          dateIso: '2026-11-28',
          score: 9,
          total: 10,
          durationSeconds: 300),
    ]);
    expect(r.recent.map((a) => a.title), [
      'GK / Current Affairs practice',
      'English & RC practice',
      'Quantitative practice',
    ]);
  });

  test('recent activity only lists records inside the range', () {
    final r = build(ReportRange.week, quizzes: [
      const QuizAttempt(
          section: QuizSection.quant,
          dateIso: '2026-11-10', // outside the 7-day window
          score: 5,
          total: 10,
          durationSeconds: 300),
      const QuizAttempt(
          section: QuizSection.english,
          dateIso: '2026-11-27',
          score: 6,
          total: 10,
          durationSeconds: 300),
    ], mocks: [
      mock('2026-11-01', 30, 5, 60),
    ]);
    expect(r.recent.map((a) => a.title), ['English & RC practice']);
  });

  test('share text carries the key numbers', () {
    final r = build(ReportRange.week,
        seconds: {'2026-11-28': 3900},
        streak: 4,
        mocks: [mock('2026-11-28', 50, 10, 120)]);
    final text = r.toShareText();
    expect(text, contains('Last 7 days'));
    expect(text, contains('Time in app: 1h 5m'));
    expect(text, contains('streak: 4 days'));
    expect(text, contains('Latest: 47.5/120'));
  });

  test('formatters', () {
    expect(formatDuration(0), '0m');
    expect(formatDuration(45), '<1m');
    expect(formatDuration(125), '2m');
    expect(formatDuration(7200), '2h');
    expect(formatScore(47.5), '47.5');
    expect(formatScore(47.25), '47.25');
    expect(formatScore(48), '48');
    expect(formatDate('2026-11-28'), '28 Nov 2026');
  });
}
