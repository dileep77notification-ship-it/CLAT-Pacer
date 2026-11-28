// ============================================================================
// USAGE TRACKER SERVICE
// Measures how long the app is actually open in the foreground, per calendar
// day, for the Parent Dashboard. Nothing leaves the device.
//
// How it counts:
//   - A "visible stretch" starts when the app is resumed (or launched) and
//     ends when it is hidden, paused or detached. `inactive` alone (e.g. the
//     Android notification shade pulled down) does not stop the clock.
//   - Elapsed time is flushed into the day's bucket every 30 seconds and when
//     the stretch ends, so a killed app loses at most ~30 seconds.
//   - A stretch that crosses midnight is split between the two days.
//   - Any single flush is capped at [maxFlushGap]. If the OS froze the app
//     without telling us (timer suspended, clock change), we would rather
//     under-count than credit hours the student never spent.
//
// Storage (SharedPreferences, JSON):
//   usage_daily_seconds  {"2026-11-28": 1520, ...}
//   usage_daily_opens    {"2026-11-28": 3, ...}
//   usage_tracking_since "2026-11-28"  (first day tracking ran, so the
//                                       dashboard can say history before
//                                       that is missing rather than zero)
// Entries older than [retentionDays] are pruned.
// ============================================================================

import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/activity_models.dart';

class UsageSnapshot {
  final Map<String, int> dailySeconds;
  final Map<String, int> dailyOpens;
  final String? trackingSince;

  const UsageSnapshot({
    required this.dailySeconds,
    required this.dailyOpens,
    required this.trackingSince,
  });

  static const empty =
      UsageSnapshot(dailySeconds: {}, dailyOpens: {}, trackingSince: null);
}

class UsageTrackerService with WidgetsBindingObserver {
  UsageTrackerService._();
  static final UsageTrackerService instance = UsageTrackerService._();

  static const _kSeconds = 'usage_daily_seconds';
  static const _kOpens = 'usage_daily_opens';
  static const _kSince = 'usage_tracking_since';

  static const Duration flushInterval = Duration(seconds: 30);
  static const Duration maxFlushGap = Duration(minutes: 5);
  static const int retentionDays = 400;

  bool _initialised = false;
  DateTime? _lastMark; // non-null while the app is visible
  Timer? _timer;
  Future<void> _pending = Future.value();

  /// Call once from main() after WidgetsFlutterBinding.ensureInitialized().
  Future<void> init() async {
    if (_initialised) return;
    _initialised = true;
    WidgetsBinding.instance.addObserver(this);
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getString(_kSince) == null) {
        await prefs.setString(_kSince, dateKey(DateTime.now()));
      }
    } catch (_) {
      // Tracking is best-effort; never block app start-up.
    }
    _startStretch();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.resumed:
        _startStretch();
      case AppLifecycleState.hidden:
      case AppLifecycleState.paused:
      case AppLifecycleState.detached:
        _endStretch();
      case AppLifecycleState.inactive:
        break;
    }
  }

  void _startStretch() {
    if (_lastMark != null) return;
    _lastMark = DateTime.now();
    _enqueue((prefs) async {
      final opens = _readMap(prefs, _kOpens);
      final today = dateKey(DateTime.now());
      opens[today] = (opens[today] ?? 0) + 1;
      await prefs.setString(_kOpens, jsonEncode(opens));
    });
    _timer?.cancel();
    _timer = Timer.periodic(flushInterval, (_) => _flush());
  }

  void _endStretch() {
    if (_lastMark == null) return;
    _timer?.cancel();
    _timer = null;
    _flush();
    _lastMark = null;
  }

  void _flush() {
    final from = _lastMark;
    if (from == null) return;
    final now = DateTime.now();
    _lastMark = now;
    _enqueue((prefs) async {
      final secs = addInterval(_readMap(prefs, _kSeconds), from, now);
      prune(secs, now);
      await prefs.setString(_kSeconds, jsonEncode(secs));
    });
  }

  /// Serialises writes so two quick flushes can't read-modify-write over
  /// each other.
  void _enqueue(Future<void> Function(SharedPreferences prefs) op) {
    _pending = _pending.then((_) async {
      try {
        await op(await SharedPreferences.getInstance());
      } catch (_) {
        // Best-effort: a failed write loses one flush, nothing else.
      }
    });
  }

  /// Flushes the current stretch so a reader sees up-to-the-second numbers.
  Future<void> flushNow() async {
    if (!_initialised) return; // nothing tracked (e.g. widget tests)
    _flush();
    await _pending;
  }

  static Future<UsageSnapshot> load() async {
    final prefs = await SharedPreferences.getInstance();
    return UsageSnapshot(
      dailySeconds: _readMap(prefs, _kSeconds),
      dailyOpens: _readMap(prefs, _kOpens),
      trackingSince: prefs.getString(_kSince),
    );
  }

  static Map<String, int> _readMap(SharedPreferences prefs, String key) {
    final raw = prefs.getString(key);
    if (raw == null) return {};
    try {
      return (jsonDecode(raw) as Map<String, dynamic>)
          .map((k, v) => MapEntry(k, (v as num).toInt()));
    } catch (_) {
      return {};
    }
  }

  // ---- Pure helpers (unit tested) ------------------------------------------

  /// Adds the time between [from] and [to] to [buckets] (date -> seconds),
  /// splitting at local midnight and capping the whole interval at
  /// [maxFlushGap]. Returns the same map for chaining.
  static Map<String, int> addInterval(
      Map<String, int> buckets, DateTime from, DateTime to) {
    if (!to.isAfter(from)) return buckets;
    var start = from;
    if (to.difference(start) > maxFlushGap) {
      start = to.subtract(maxFlushGap);
    }
    while (start.isBefore(to)) {
      final nextMidnight = DateTime(start.year, start.month, start.day + 1);
      final end = nextMidnight.isBefore(to) ? nextMidnight : to;
      final key = dateKey(start);
      buckets[key] = (buckets[key] ?? 0) + end.difference(start).inSeconds;
      start = end;
    }
    return buckets;
  }

  /// Drops buckets older than [retentionDays] before [now].
  static void prune(Map<String, int> buckets, DateTime now) {
    final cutoff = dateKey(
        DateTime(now.year, now.month, now.day - retentionDays));
    buckets.removeWhere((k, _) => k.compareTo(cutoff) < 0);
  }
}
