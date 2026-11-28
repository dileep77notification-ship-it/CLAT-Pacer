import 'package:flutter_test/flutter_test.dart';

import 'package:clat_pacer/services/usage_tracker_service.dart';

void main() {
  group('UsageTrackerService.addInterval', () {
    test('adds seconds to the day the interval falls in', () {
      final b = UsageTrackerService.addInterval(
          {}, DateTime(2026, 11, 28, 10), DateTime(2026, 11, 28, 10, 0, 30));
      expect(b, {'2026-11-28': 30});
    });

    test('accumulates onto an existing bucket', () {
      final b = UsageTrackerService.addInterval({'2026-11-28': 100},
          DateTime(2026, 11, 28, 10), DateTime(2026, 11, 28, 10, 1));
      expect(b['2026-11-28'], 160);
    });

    test('splits an interval that crosses midnight', () {
      final b = UsageTrackerService.addInterval({},
          DateTime(2026, 11, 28, 23, 59, 40), DateTime(2026, 11, 29, 0, 0, 20));
      expect(b, {'2026-11-28': 20, '2026-11-29': 20});
    });

    test('caps a single flush so a frozen app is not over-credited', () {
      final b = UsageTrackerService.addInterval(
          {}, DateTime(2026, 11, 28, 8), DateTime(2026, 11, 28, 12));
      expect(b['2026-11-28'], UsageTrackerService.maxFlushGap.inSeconds);
    });

    test('ignores zero or backwards intervals (clock changes)', () {
      final t = DateTime(2026, 11, 28, 10);
      expect(UsageTrackerService.addInterval({}, t, t), isEmpty);
      expect(
          UsageTrackerService.addInterval(
              {}, t, t.subtract(const Duration(minutes: 1))),
          isEmpty);
    });
  });

  test('prune drops buckets older than the retention window', () {
    final b = {'2025-01-01': 5, '2026-11-01': 7};
    UsageTrackerService.prune(b, DateTime(2026, 11, 28));
    expect(b, {'2026-11-01': 7});
  });
}
