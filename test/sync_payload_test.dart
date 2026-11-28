import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:clat_pacer/cloud/sync_payload.dart';
import 'package:clat_pacer/models/activity_models.dart';
import 'package:clat_pacer/models/mock_models.dart';
import 'package:clat_pacer/models/quiz_models.dart';
import 'package:clat_pacer/models/topic_performance_models.dart';
import 'package:clat_pacer/services/parent_data.dart';
import 'package:clat_pacer/services/parent_report.dart';
import 'package:clat_pacer/services/usage_tracker_service.dart';

ParentData sample({
  Map<String, int> seconds = const {'2026-11-27': 600, '2026-11-28': 1200},
  String since = '2026-11-20',
  int streak = 2,
  List<TopicRecord>? topics,
}) =>
    ParentData(
      usage: UsageSnapshot(
          dailySeconds: seconds,
          dailyOpens: const {'2026-11-28': 3},
          trackingSince: since),
      quizzes: const [
        QuizAttempt(
            section: QuizSection.quant,
            dateIso: '2026-11-28',
            score: 6,
            total: 10,
            durationSeconds: 500),
      ],
      mocks: const [
        MockAttempt(
          dateIso: '2026-11-27',
          durationSeconds: 3600,
          totalQuestions: 60,
          sections: [
            MockSectionResult(
                section: QuizSection.english,
                label: 'English',
                totalQuestions: 60,
                correct: 40,
                wrong: 8,
                unattempted: 12),
          ],
        ),
      ],
      sprints: const [
        SprintSession(
            dateIso: '2026-11-28',
            wpm: 220,
            wordsRead: 600,
            score: 4,
            total: 5,
            durationSeconds: 400),
      ],
      topics: topics ??
          const [
            TopicRecord(
                section: 'quant',
                topic: 'ratio',
                correct: true,
                dateIso: '2026-11-28'),
            TopicRecord(
                section: 'quant',
                topic: 'ratio',
                correct: false,
                dateIso: '2026-11-28'),
            TopicRecord(
                section: 'quant',
                topic: 'ratio',
                correct: true,
                dateIso: '2026-11-28'),
          ],
      streak: streak,
    );

final now = DateTime(2026, 11, 28, 21);

/// Simulates the Firestore round trip (JSON in, loosely typed maps out).
Map<String, dynamic> roundTrip(Map<String, dynamic> m) =>
    jsonDecode(jsonEncode(m)) as Map<String, dynamic>;

void main() {
  test('one device round-trips to an identical report', () {
    final data = sample();
    final payload = buildDevicePayload(
        data: data, deviceId: 'abc', platform: 'android', now: now);
    expect((payload['topics'] as List).single,
        {'d': '2026-11-28', 's': 'quant', 't': 'ratio', 'n': 3, 'c': 2});

    final back = mergeDevicePayloads([roundTrip(payload)]);
    ParentReport rep(ParentData d) => ParentReport.build(
        range: ReportRange.all,
        now: now,
        usage: d.usage,
        quizzes: d.quizzes,
        mocks: d.mocks,
        sprints: d.sprints,
        topics: d.topics,
        streak: d.streak);
    final a = rep(data), b = rep(back);
    expect(b.toShareText(), a.toShareText());
    expect(b.appSeconds, 1800);
    expect(b.topicsAttempts, a.topicsAttempts);
  });

  test('two devices merge: usage summed, lists combined, max streak', () {
    final phone = buildDevicePayload(
        data: sample(streak: 2),
        deviceId: 'phone',
        platform: 'android',
        now: now);
    final pc = buildDevicePayload(
        data: sample(
            seconds: const {'2026-11-28': 300}, since: '2026-11-25', streak: 5),
        deviceId: 'pc',
        platform: 'windows',
        now: now);
    final merged = mergeDevicePayloads(
      [roundTrip(phone), roundTrip(pc)],
      updatedAt: (d) => d['deviceId'] == 'pc'
          ? DateTime(2026, 11, 28, 20)
          : DateTime(2026, 11, 28, 9),
    );
    expect(merged.usage.dailySeconds['2026-11-28'], 1500);
    expect(merged.usage.trackingSince, '2026-11-20');
    expect(merged.quizzes, hasLength(2));
    expect(merged.mocks, hasLength(2));
    expect(merged.topics, hasLength(6));
    expect(merged.streak, 5);
    expect(merged.syncedAt, DateTime(2026, 11, 28, 20));
  });

  test('old topic rows are dropped after the retention window', () {
    final payload = buildDevicePayload(
      data: sample(topics: const [
        TopicRecord(
            section: 'quant', topic: 'old', correct: true, dateIso: '2025-01-01'),
        TopicRecord(
            section: 'quant', topic: 'new', correct: true, dateIso: '2026-11-01'),
      ]),
      deviceId: 'x',
      platform: 'android',
      now: now,
    );
    expect((payload['topics'] as List).map((t) => (t as Map)['t']), ['new']);
  });

  test('size guard keeps the document under the limit', () {
    final many = <TopicRecord>[
      for (var d = 0; d < 170; d++)
        for (var t = 0; t < 120; t++)
          TopicRecord(
            section: 'legal_reasoning',
            topic: 'a_fairly_long_topic_label_number_$t',
            correct: t.isEven,
            dateIso: dateKey(DateTime(2026, 11, 28 - d)),
          ),
    ];
    final payload = buildDevicePayload(
        data: sample(topics: many),
        deviceId: 'x',
        platform: 'android',
        now: now);
    expect(utf8.encode(jsonEncode(payload)).length,
        lessThanOrEqualTo(maxApproxBytes));
    // Newest rows survive, oldest go first.
    final rows = payload['topics'] as List;
    expect((rows.last as Map)['d'], '2026-11-28');
  });

  test('empty family gives empty data', () {
    final d = mergeDevicePayloads([]);
    expect(d.quizzes, isEmpty);
    expect(d.usage.trackingSince, isNull);
    expect(d.syncedAt, isNull);
  });
}

extension on ParentReport {
  int get topicsAttempts =>
      weakTopics.fold<int>(0, (a, t) => a + t.attempts) +
      strongTopics.fold<int>(0, (a, t) => a + t.attempts);
}
