// Loads ParentData from this device's own storage.

import 'package:shared_preferences/shared_preferences.dart';

import 'mock_storage_service.dart';
import 'parent_data.dart';
import 'quiz_storage_service.dart';
import 'sprint_history_service.dart';
import 'topic_performance_service.dart';
import 'usage_tracker_service.dart';

/// Same key StorageService (main.dart) writes the Daily Sprint streak to.
/// Read directly so this file (and the web dashboard) need not import
/// main.dart.
const _kStreak = 'clat_streak';

Future<ParentData> loadLocalParentData() async {
  // Credit the time spent up to now.
  await UsageTrackerService.instance.flushNow();
  final prefs = await SharedPreferences.getInstance();
  return ParentData(
    usage: await UsageTrackerService.load(),
    quizzes: await QuizStorageService.loadAttempts(),
    mocks: await MockStorageService.loadAttempts(),
    sprints: await SprintHistoryService.load(),
    topics: await TopicPerformanceService.loadRecords(),
    streak: prefs.getInt(_kStreak) ?? 0,
  );
}
