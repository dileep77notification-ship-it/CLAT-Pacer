// ============================================================================
// PARENT DATA
// The raw inputs ParentReport aggregates, plus where they came from. The
// Parent Dashboard screen takes a loader returning this, so the same screen
// renders on-device data (in the app) or synced data (hosted web dashboard).
// ============================================================================

import '../models/activity_models.dart';
import '../models/mock_models.dart';
import '../models/quiz_models.dart';
import '../models/topic_performance_models.dart';
import 'usage_tracker_service.dart' show UsageSnapshot;

class ParentData {
  final UsageSnapshot usage;
  final List<QuizAttempt> quizzes;
  final List<MockAttempt> mocks;
  final List<SprintSession> sprints;
  final List<TopicRecord> topics;
  final int streak;

  /// When the newest synced copy was written; null for on-device data.
  final DateTime? syncedAt;

  const ParentData({
    required this.usage,
    required this.quizzes,
    required this.mocks,
    required this.sprints,
    required this.topics,
    required this.streak,
    this.syncedAt,
  });
}
