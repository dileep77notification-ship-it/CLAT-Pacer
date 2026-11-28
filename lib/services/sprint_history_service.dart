// ============================================================================
// SPRINT HISTORY SERVICE
// Append-only log of Daily Sprint passages (see SprintSession). Written when
// the student submits a passage's questions, so the score is kept even if
// they skip the flashcards afterwards. StorageService's running totals in
// main.dart are untouched and still drive the Home screen.
// ============================================================================

import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/activity_models.dart';

class SprintHistoryService {
  static const _kSessions = 'sprint_sessions';

  static Future<void> record(SprintSession session) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kSessions);
    final list = raw == null ? <dynamic>[] : jsonDecode(raw) as List;
    list.add(session.toJson());
    await prefs.setString(_kSessions, jsonEncode(list));
  }

  static Future<List<SprintSession>> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kSessions);
    if (raw == null) return [];
    return (jsonDecode(raw) as List)
        .map((e) => SprintSession.fromJson(e as Map<String, dynamic>))
        .toList();
  }
}
