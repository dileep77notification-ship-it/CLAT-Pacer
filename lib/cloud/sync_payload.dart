// ============================================================================
// SYNC PAYLOAD
// Pure conversion between ParentData and the Firestore document each student
// device writes. No Firebase imports, so it is unit tested directly.
//
// Firestore layout (see firestore.rules):
//   families/{uid}/devices/{deviceId}   one document per student device
//
// One family account (uid) can have several student devices (an Android
// phone now, a Windows PC later); the web dashboard merges them.
//
// Each document holds the whole history for that device. To stay well under
// Firestore's 1 MiB document limit for years of use, per-question topic
// outcomes are collapsed to one row per (day, section, topic) and kept for
// [topicRetentionDays]; if the encoded size still exceeds [maxApproxBytes],
// the oldest topic rows are dropped first. Every other list is tiny per row.
// ============================================================================

import 'dart:convert';

import '../models/activity_models.dart';
import '../models/mock_models.dart';
import '../models/quiz_models.dart';
import '../models/topic_performance_models.dart';
import '../services/parent_data.dart';
import '../services/usage_tracker_service.dart' show UsageSnapshot;

const int kSyncSchema = 1;
const int topicRetentionDays = 180;
const int maxApproxBytes = 800 * 1024;

/// Builds the map one device writes. `updatedAt` is added by the caller (a
/// server timestamp) so it is not part of this pure function.
Map<String, dynamic> buildDevicePayload({
  required ParentData data,
  required String deviceId,
  required String platform,
  required DateTime now,
}) {
  final cutoff = dateKey(
      DateTime(now.year, now.month, now.day - topicRetentionDays));

  // Collapse topic records: (date, section, topic) -> [attempts, correct].
  final grouped = <String, List<int>>{};
  final keys = <String, List<String>>{};
  for (final r in data.topics) {
    if (r.dateIso.compareTo(cutoff) < 0) continue;
    final k = '${r.dateIso}|${r.section}|${r.topic}';
    keys[k] = [r.dateIso, r.section, r.topic];
    final v = grouped.putIfAbsent(k, () => [0, 0]);
    v[0]++;
    if (r.correct) v[1]++;
  }
  final topicRows = grouped.entries
      .map((e) => {
            'd': keys[e.key]![0],
            's': keys[e.key]![1],
            't': keys[e.key]![2],
            'n': e.value[0],
            'c': e.value[1],
          })
      .toList()
    ..sort((a, b) => (a['d'] as String).compareTo(b['d'] as String));

  final payload = <String, dynamic>{
    'schema': kSyncSchema,
    'deviceId': deviceId,
    'platform': platform,
    'streak': data.streak,
    'usage': {
      'seconds': data.usage.dailySeconds,
      'opens': data.usage.dailyOpens,
      'since': data.usage.trackingSince,
    },
    'quizzes': data.quizzes.map((q) => q.toJson()).toList(),
    'mocks': data.mocks.map((m) => m.toJson()).toList(),
    'sprints': data.sprints.map((s) => s.toJson()).toList(),
    'topics': topicRows,
  };

  // Size guard: drop oldest topic rows until it fits.
  while (topicRows.isNotEmpty &&
      utf8.encode(jsonEncode(payload)).length > maxApproxBytes) {
    topicRows.removeRange(0, (topicRows.length / 10).ceil());
  }
  return payload;
}

/// Merges every device document of a family into one ParentData.
/// [docs] are the raw document maps; [updatedAt] reads each one's timestamp
/// (kept as a callback so this file needn't know Firestore's Timestamp type).
ParentData mergeDevicePayloads(
  List<Map<String, dynamic>> docs, {
  DateTime? Function(Map<String, dynamic> doc)? updatedAt,
}) {
  final seconds = <String, int>{};
  final opens = <String, int>{};
  String? since;
  final quizzes = <QuizAttempt>[];
  final mocks = <MockAttempt>[];
  final sprints = <SprintSession>[];
  final topics = <TopicRecord>[];
  var streak = 0;
  DateTime? synced;

  Map<String, int> intMap(Object? raw) => raw is Map
      ? raw.map((k, v) => MapEntry(k.toString(), (v as num).toInt()))
      : <String, int>{};

  for (final doc in docs) {
    final usage = (doc['usage'] as Map?) ?? const {};
    intMap(usage['seconds'])
        .forEach((k, v) => seconds[k] = (seconds[k] ?? 0) + v);
    intMap(usage['opens']).forEach((k, v) => opens[k] = (opens[k] ?? 0) + v);
    final s = usage['since'] as String?;
    if (s != null && (since == null || s.compareTo(since) < 0)) since = s;

    for (final q in (doc['quizzes'] as List?) ?? const []) {
      quizzes.add(QuizAttempt.fromJson(Map<String, dynamic>.from(q as Map)));
    }
    for (final m in (doc['mocks'] as List?) ?? const []) {
      mocks.add(MockAttempt.fromJson(_deepMap(m as Map)));
    }
    for (final sp in (doc['sprints'] as List?) ?? const []) {
      sprints
          .add(SprintSession.fromJson(Map<String, dynamic>.from(sp as Map)));
    }
    for (final t in (doc['topics'] as List?) ?? const []) {
      final row = t as Map;
      final n = (row['n'] as num).toInt();
      final c = (row['c'] as num).toInt();
      for (var i = 0; i < n; i++) {
        topics.add(TopicRecord(
          section: row['s'] as String,
          topic: row['t'] as String,
          correct: i < c,
          dateIso: row['d'] as String,
        ));
      }
    }
    final st = (doc['streak'] as num?)?.toInt() ?? 0;
    if (st > streak) streak = st;
    final u = updatedAt?.call(doc);
    if (u != null && (synced == null || u.isAfter(synced))) synced = u;
  }

  return ParentData(
    usage: UsageSnapshot(
        dailySeconds: seconds, dailyOpens: opens, trackingSince: since),
    quizzes: quizzes,
    mocks: mocks,
    sprints: sprints,
    topics: topics,
    streak: streak,
    syncedAt: synced,
  );
}

/// Firestore hands back nested maps typed Map<String, dynamic> on some
/// platforms and Map<Object?, Object?> on others; normalise recursively.
Map<String, dynamic> _deepMap(Map raw) => raw.map((k, v) => MapEntry(
      k.toString(),
      v is Map
          ? _deepMap(v)
          : v is List
              ? v.map((e) => e is Map ? _deepMap(e) : e).toList()
              : v,
    ));
