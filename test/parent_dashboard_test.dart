import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:clat_pacer/models/activity_models.dart';
import 'package:clat_pacer/screens/parent_dashboard_screen.dart';
import 'package:clat_pacer/services/sprint_history_service.dart';
import 'package:clat_pacer/theme/app_theme.dart';

Future<void> pumpDashboard(WidgetTester tester) async {
  await tester.binding.setSurfaceSize(const Size(412, 2600));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(MaterialApp(
    theme: buildAppTheme(),
    home: const ParentDashboardScreen(),
  ));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('shows empty states with no data', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await pumpDashboard(tester);
    expect(find.text('Parent Dashboard'), findsOneWidget);
    expect(find.text('No activity in this period yet.'), findsOneWidget);
    expect(find.text('No mock test taken in this period.'), findsOneWidget);
  });

  testWidgets('shows usage and scores from stored data', (tester) async {
    final today = dateKey(DateTime.now());
    SharedPreferences.setMockInitialValues({
      'usage_daily_seconds': jsonEncode({today: 2700}),
      'usage_tracking_since': today,
      'clat_streak': 3,
      'quiz_attempts': jsonEncode([
        {
          'section': 'quant',
          'date': today,
          'score': 7,
          'total': 10,
          'duration_seconds': 600,
        }
      ]),
      'mock_attempts': jsonEncode([
        {
          'date': today,
          'duration_seconds': 3600,
          'total_questions': 60,
          'sections': [
            {
              'section': 'english',
              'label': 'English',
              'total_questions': 60,
              'correct': 40,
              'wrong': 8,
              'unattempted': 12,
            }
          ],
        }
      ]),
    });
    await pumpDashboard(tester);

    expect(find.text('45m'), findsOneWidget); // time in app
    expect(find.text('38/60'), findsWidgets); // mock net: 40 - 8*0.25
    expect(find.text('Quantitative'), findsOneWidget);
    expect(find.text('English & RC'), findsOneWidget);
    expect(find.text('Half mock test'), findsOneWidget);

    // Switching range re-aggregates without reloading.
    await tester.tap(find.text('All time'));
    await tester.pumpAndSettle();
    expect(find.text('45m'), findsOneWidget);
  });

  test('sprint history round-trips through storage', () async {
    SharedPreferences.setMockInitialValues({});
    await SprintHistoryService.record(const SprintSession(
        dateIso: '2026-11-28',
        wpm: 210,
        wordsRead: 640,
        score: 4,
        total: 5,
        durationSeconds: 380));
    final all = await SprintHistoryService.load();
    expect(all.single.wpm, 210);
    expect(all.single.score, 4);
    expect(all.single.durationSeconds, 380);
  });
}
