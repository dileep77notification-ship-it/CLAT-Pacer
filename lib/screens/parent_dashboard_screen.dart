// ============================================================================
// PARENT DASHBOARD
// A read-only view for a parent: how much the student uses the app and how
// they are scoring. All numbers come from ParentReport (services/
// parent_report.dart), built from data already stored on this device. The
// "Copy report" button puts a plain-text summary on the clipboard to paste
// into WhatsApp / SMS / email.
// ============================================================================

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;

import '../main.dart' show StorageService, DashboardStats;
import '../models/mock_models.dart';
import '../models/quiz_models.dart';
import '../models/topic_performance_models.dart';
import '../models/activity_models.dart';
import '../services/mock_storage_service.dart';
import '../services/parent_report.dart';
import '../services/quiz_storage_service.dart';
import '../services/sprint_history_service.dart';
import '../services/topic_performance_service.dart';
import '../services/usage_tracker_service.dart';
import '../theme/app_theme.dart';
import '../widgets/home_widgets.dart' show AppPill;

/// Raw inputs, loaded once; switching the range only re-aggregates.
class _RawData {
  final UsageSnapshot usage;
  final List<QuizAttempt> quizzes;
  final List<MockAttempt> mocks;
  final List<SprintSession> sprints;
  final List<TopicRecord> topics;
  final int streak;
  const _RawData(this.usage, this.quizzes, this.mocks, this.sprints,
      this.topics, this.streak);
}

class ParentDashboardScreen extends StatefulWidget {
  const ParentDashboardScreen({super.key});

  @override
  State<ParentDashboardScreen> createState() => _ParentDashboardScreenState();
}

class _ParentDashboardScreenState extends State<ParentDashboardScreen> {
  ReportRange _range = ReportRange.week;
  late Future<_RawData> _data;

  @override
  void initState() {
    super.initState();
    _data = _load();
  }

  Future<_RawData> _load() async {
    // Credit the time spent up to now (including on this screen's parent).
    await UsageTrackerService.instance.flushNow();
    final results = await Future.wait([
      UsageTrackerService.load(),
      QuizStorageService.loadAttempts(),
      MockStorageService.loadAttempts(),
      SprintHistoryService.load(),
      TopicPerformanceService.loadRecords(),
      StorageService.loadStats(),
    ]);
    return _RawData(
      results[0] as UsageSnapshot,
      results[1] as List<QuizAttempt>,
      results[2] as List<MockAttempt>,
      results[3] as List<SprintSession>,
      results[4] as List<TopicRecord>,
      (results[5] as DashboardStats).streak,
    );
  }

  ParentReport _build(_RawData d) => ParentReport.build(
        range: _range,
        now: DateTime.now(),
        usage: d.usage,
        quizzes: d.quizzes,
        mocks: d.mocks,
        sprints: d.sprints,
        topics: d.topics,
        streak: d.streak,
      );

  Future<void> _copy(ParentReport r) async {
    await Clipboard.setData(ClipboardData(text: r.toShareText()));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Report copied. Paste it into WhatsApp or SMS.')),
    );
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<_RawData>(
      future: _data,
      builder: (context, snap) {
        final report = snap.hasData ? _build(snap.data!) : null;
        return Scaffold(
          appBar: AppBar(
            title: const Text('Parent Dashboard'),
            actions: [
              if (report != null)
                IconButton(
                  tooltip: 'Copy report',
                  icon: const Icon(Icons.copy_all_rounded),
                  onPressed: () => _copy(report),
                ),
            ],
          ),
          body: snap.hasError
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text('Could not load progress: ${snap.error}',
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: AppColors.textMuted)),
                  ),
                )
              : report == null
                  ? const Center(
                      child: CircularProgressIndicator(
                          color: AppColors.primary))
                  : RefreshIndicator(
                      onRefresh: () async {
                        setState(() => _data = _load());
                        await _data;
                      },
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 720),
                          child: _content(report),
                        ),
                      ),
                    ),
        );
      },
    );
  }

  Widget _content(ParentReport r) {
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(
          AppStyle.pagePadding, 8, AppStyle.pagePadding, 32),
      children: [
        _rangePicker(),
        const SizedBox(height: 16),
        if (r.trackingSince != null &&
            r.trackingSince!.compareTo(dateKey(r.today
                    .subtract(Duration(days: r.daysCovered - 1)))) >
                0)
          _Note(
            'Time-in-app tracking started on ${formatDate(r.trackingSince!)}. '
            'Scores from before then are included; app time before then was '
            'not recorded.',
          ),
        if (!r.hasAnyActivity)
          const _Note('No activity in this period yet.'),
        _kpis(r),
        const SizedBox(height: AppStyle.sectionGap),
        _usageCard(r),
        const SizedBox(height: AppStyle.sectionGap),
        const SectionHeader(
          title: 'Scores',
          subtitle: 'Practice sets, mock tests and Daily Sprint questions',
        ),
        _mockCard(r),
        const SizedBox(height: 14),
        _sectionsCard(r),
        const SizedBox(height: 14),
        _sprintCard(r),
        if (r.weakTopics.isNotEmpty || r.strongTopics.isNotEmpty) ...[
          const SizedBox(height: 14),
          _topicsCard(r),
        ],
        const SizedBox(height: AppStyle.sectionGap),
        _recentCard(r),
        const SizedBox(height: 20),
        SizedBox(
          height: 52,
          child: OutlinedButton.icon(
            icon: const Icon(Icons.copy_all_rounded),
            label: const Text('Copy report to share'),
            onPressed: () => _copy(r),
          ),
        ),
      ],
    );
  }

  Widget _rangePicker() {
    return Wrap(
      spacing: 10,
      runSpacing: 8,
      children: [
        for (final range in ReportRange.values)
          AppPill(
            label: range.shortLabel,
            icon: range == ReportRange.all
                ? Icons.all_inclusive_rounded
                : Icons.date_range_rounded,
            selected: _range == range,
            onTap: () => setState(() => _range = range),
          ),
      ],
    );
  }

  // ---- KPIs ---------------------------------------------------------------

  Widget _kpis(ParentReport r) {
    String? timeDelta;
    if (r.previousAppSeconds != null &&
        (r.previousAppSeconds! > 0 || r.appSeconds > 0)) {
      final diff = r.appSeconds - r.previousAppSeconds!;
      timeDelta = diff == 0
          ? 'Same as previous ${r.rangeDays} days'
          : '${diff > 0 ? '+' : '−'}${formatDuration(diff.abs())} vs previous ${r.rangeDays} days';
    }
    String? accDelta;
    if (r.accuracy != null && r.previousAccuracy != null) {
      final pts = ((r.accuracy! - r.previousAccuracy!) * 100).round();
      accDelta = pts == 0
          ? 'Same as previous ${r.rangeDays} days'
          : '${pts > 0 ? '+' : '−'}${pts.abs()} pts vs previous ${r.rangeDays} days';
    }
    final tiles = [
      _Kpi(
        icon: Icons.schedule_rounded,
        color: AppColors.primaryText,
        label: 'Time in app',
        value: formatDuration(r.appSeconds),
        footnote: timeDelta ??
            'Avg ${formatDuration((r.avgMinutesPerDay * 60).round())} a day',
      ),
      _Kpi(
        icon: Icons.event_available_rounded,
        color: AppColors.successText,
        label: 'Active days',
        value: '${r.activeDays}',
        suffix: ' / ${r.daysCovered}',
        footnote: r.lastActive == null
            ? 'Not active yet'
            : 'Last active ${_relativeDay(r.lastActive!, r.today)}',
      ),
      _Kpi(
        icon: Icons.fact_check_rounded,
        color: AppColors.warningText,
        label: 'Accuracy',
        value: r.accuracy == null ? '—' : formatPercent(r.accuracy!),
        footnote: accDelta ?? '${r.questionsAnswered} questions answered',
      ),
      _Kpi(
        icon: Icons.local_fire_department_rounded,
        color: AppColors.dangerText,
        label: 'Sprint streak',
        value: '${r.streak}',
        suffix: r.streak == 1 ? ' day' : ' days',
        footnote: 'Practice time ${formatDuration(r.practiceSeconds)}',
      ),
    ];
    return LayoutBuilder(builder: (context, c) {
      final cols = c.maxWidth >= 560 ? 4 : 2;
      const gap = 12.0;
      final w = (c.maxWidth - gap * (cols - 1)) / cols;
      return Wrap(
        spacing: gap,
        runSpacing: gap,
        children: [for (final t in tiles) SizedBox(width: w, child: t)],
      );
    });
  }

  // ---- Usage chart --------------------------------------------------------

  Widget _usageCard(ParentReport r) {
    final days = r.chartDays;
    final maxSecs = days.fold<int>(0, (m, d) => d.seconds > m ? d.seconds : m);
    // 7 bars: weekday letters. Longer: a date every 7th bar, counted back
    // from today so today is always labelled.
    bool labelled(int i) =>
        days.length <= 7 || (days.length - 1 - i) % 7 == 0;
    const weekday = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];
    return _Panel(
      title: 'Daily time in app',
      subtitle: days.length < r.daysCovered
          ? 'Last ${days.length} days · teal dot = practised that day'
          : 'Teal dot = practised that day',
      trailing: maxSecs == 0 ? null : 'Peak ${formatDuration(maxSecs)}',
      child: SizedBox(
        height: 150,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            for (var i = 0; i < days.length; i++)
              Expanded(
                child: Tooltip(
                  message:
                      '${formatShortDate(dateKey(days[i].day))}: ${formatDuration(days[i].seconds)}'
                      '${days[i].practised ? ' · practised' : ''}',
                  child: Padding(
                    padding: EdgeInsets.symmetric(
                        horizontal: days.length > 14 ? 1.5 : 4),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        Flexible(
                          child: FractionallySizedBox(
                            heightFactor: maxSecs == 0
                                ? 0.02
                                : (days[i].seconds / maxSecs).clamp(0.02, 1.0),
                            child: Container(
                              decoration: BoxDecoration(
                                color: days[i].seconds == 0
                                    ? AppColors.tint
                                    : AppColors.primary,
                                borderRadius: BorderRadius.circular(4),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Container(
                          width: 5,
                          height: 5,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: days[i].practised
                                ? AppColors.success
                                : Colors.transparent,
                          ),
                        ),
                        const SizedBox(height: 3),
                        SizedBox(
                          height: 14,
                          child: labelled(i)
                              ? FittedBox(
                                  child: Text(
                                    days.length <= 7
                                        ? weekday[days[i].day.weekday - 1]
                                        : '${days[i].day.day}',
                                    style: const TextStyle(
                                        fontSize: 11,
                                        color: AppColors.textMuted),
                                  ),
                                )
                              : null,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  // ---- Scores -------------------------------------------------------------

  Widget _mockCard(ParentReport r) {
    if (r.mocks.isEmpty) {
      return const _Panel(
        title: 'Mock tests',
        child: _Empty('No mock test taken in this period.'),
      );
    }
    final latest = r.latestMock!, best = r.bestMock!;
    final change = r.mockChange;
    final shown = r.mocks.length > 6
        ? r.mocks.sublist(r.mocks.length - 6)
        : r.mocks;
    return _Panel(
      title: 'Mock tests',
      subtitle: '${r.mocks.length} taken · +1 right, −0.25 wrong',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _MiniStat(
                  label: 'Latest',
                  value: '${formatScore(latest.net)}/${formatScore(latest.max)}',
                  detail: change == null
                      ? formatPercent(latest.percent)
                      : '${formatPercent(latest.percent)} · '
                          '${change >= 0 ? '+' : '−'}${change.abs().round()} pts',
                  detailColor: change == null
                      ? AppColors.textMuted
                      : change >= 0
                          ? AppColors.successText
                          : AppColors.dangerText,
                ),
              ),
              Expanded(
                child: _MiniStat(
                  label: 'Best',
                  value: '${formatScore(best.net)}/${formatScore(best.max)}',
                  detail:
                      '${formatPercent(best.percent)} · ${formatShortDate(best.dateIso)}',
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          for (final mk in shown.reversed)
            _BarRow(
              label: formatShortDate(mk.dateIso),
              value: mk.percent,
              trailing:
                  '${formatScore(mk.net)}/${formatScore(mk.max)} · ${formatDuration(mk.durationSeconds)}',
            ),
        ],
      ),
    );
  }

  Widget _sectionsCard(ParentReport r) {
    return _Panel(
      title: 'Accuracy by section',
      subtitle: 'Practice sets and mock tests combined',
      child: r.sections.isEmpty
          ? const _Empty('No section practice or mock tests in this period.')
          : Column(
              children: [
                for (final s in r.sections)
                  _BarRow(
                    label: s.label,
                    value: s.accuracy,
                    trailing:
                        '${formatPercent(s.accuracy)} · ${s.correct}/${s.answered}',
                  ),
              ],
            ),
    );
  }

  Widget _sprintCard(ParentReport r) {
    return _Panel(
      title: 'Daily Sprint reading',
      child: r.sprintCount == 0
          ? const _Empty('No Daily Sprint passages in this period.')
          : Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: _MiniStat(
                      label: 'Passages', value: '${r.sprintCount}'),
                ),
                Expanded(
                  child: _MiniStat(
                    label: 'Reading speed',
                    value: r.sprintAvgWpm == null
                        ? '—'
                        : '${r.sprintAvgWpm!.round()}',
                    detail: 'words / min',
                  ),
                ),
                Expanded(
                  child: _MiniStat(
                    label: 'Correct',
                    value: r.sprintAccuracy == null
                        ? '—'
                        : formatPercent(r.sprintAccuracy!),
                  ),
                ),
              ],
            ),
    );
  }

  Widget _topicsCard(ParentReport r) {
    Widget list(String heading, Color color, List<TopicStats> items) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(heading,
                style: TextStyle(
                    color: color, fontWeight: FontWeight.w700, fontSize: 13)),
            const SizedBox(height: 6),
            for (final t in items)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  '${topicLabel(t.topic)} (${sectionLabel(t.section)}) · '
                  '${formatPercent(t.accuracy)} of ${t.attempts}',
                  style: const TextStyle(
                      color: AppColors.textBody, fontSize: 13.5),
                ),
              ),
          ],
        );
    return _Panel(
      title: 'Topics',
      subtitle: 'Topics with at least 3 questions in this period',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (r.weakTopics.isNotEmpty)
            list('Needs work', AppColors.dangerText, r.weakTopics),
          if (r.weakTopics.isNotEmpty && r.strongTopics.isNotEmpty)
            const SizedBox(height: 10),
          if (r.strongTopics.isNotEmpty)
            list('Going well', AppColors.successText, r.strongTopics),
        ],
      ),
    );
  }

  Widget _recentCard(ParentReport r) {
    IconData icon(ActivityKind k) => switch (k) {
          ActivityKind.quiz => Icons.edit_note_rounded,
          ActivityKind.mock => Icons.assignment_rounded,
          ActivityKind.sprint => Icons.bolt_rounded,
        };
    return _Panel(
      title: 'Recent activity',
      child: r.recent.isEmpty
          ? const _Empty('Nothing yet.')
          : Column(
              children: [
                for (final a in r.recent)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(
                      children: [
                        IconBadge(
                            icon: icon(a.kind),
                            color: AppColors.primaryText,
                            size: 36),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(a.title,
                                  style: const TextStyle(
                                      fontWeight: FontWeight.w700,
                                      color: AppColors.textPrimary,
                                      fontSize: 14)),
                              Text(a.detail,
                                  style: const TextStyle(
                                      color: AppColors.textMuted,
                                      fontSize: 12.5)),
                            ],
                          ),
                        ),
                        Text(_relativeDay(a.dateIso, r.today),
                            style: const TextStyle(
                                color: AppColors.textFaint, fontSize: 12)),
                      ],
                    ),
                  ),
              ],
            ),
    );
  }
}

String _relativeDay(String iso, DateTime today) {
  final d = DateTime.tryParse(iso);
  if (d == null) return iso;
  final diff = today.difference(DateTime(d.year, d.month, d.day)).inDays;
  if (diff <= 0) return 'today';
  if (diff == 1) return 'yesterday';
  if (diff < 7) return '$diff days ago';
  return formatShortDate(iso);
}

// ---- Small building blocks ----------------------------------------------

class _Panel extends StatelessWidget {
  final String title;
  final String? subtitle;
  final String? trailing;
  final Widget child;
  const _Panel(
      {required this.title, this.subtitle, this.trailing, required this.child});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppStyle.radiusLg),
        boxShadow: AppStyle.softShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(title,
                    style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: AppColors.textPrimary)),
              ),
              if (trailing != null)
                Text(trailing!,
                    style: const TextStyle(
                        fontSize: 12, color: AppColors.textMuted)),
            ],
          ),
          if (subtitle != null) ...[
            const SizedBox(height: 2),
            Text(subtitle!,
                style:
                    const TextStyle(fontSize: 12.5, color: AppColors.textMuted)),
          ],
          const SizedBox(height: 14),
          child,
        ],
      ),
    );
  }
}

class _Kpi extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String label;
  final String value;
  final String suffix;
  final String footnote;
  const _Kpi({
    required this.icon,
    required this.color,
    required this.label,
    required this.value,
    this.suffix = '',
    required this.footnote,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppStyle.radiusLg),
        boxShadow: AppStyle.softShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: color, size: 20),
              const SizedBox(width: 6),
              Expanded(
                child: Text(label,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        color: AppColors.textMuted,
                        fontSize: 13,
                        fontWeight: FontWeight.w600)),
              ),
            ],
          ),
          const SizedBox(height: 8),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text.rich(TextSpan(children: [
              TextSpan(
                  text: value,
                  style: const TextStyle(
                      fontSize: 26,
                      fontWeight: FontWeight.w800,
                      color: AppColors.textPrimary)),
              TextSpan(
                  text: suffix,
                  style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: AppColors.textMuted)),
            ])),
          ),
          const SizedBox(height: 4),
          Text(footnote,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: AppColors.textFaint, fontSize: 12)),
        ],
      ),
    );
  }
}

class _MiniStat extends StatelessWidget {
  final String label;
  final String value;
  final String? detail;
  final Color detailColor;
  const _MiniStat({
    required this.label,
    required this.value,
    this.detail,
    this.detailColor = AppColors.textMuted,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label,
            style: const TextStyle(color: AppColors.textMuted, fontSize: 12.5)),
        const SizedBox(height: 2),
        Text(value,
            style: const TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w800,
                color: AppColors.textPrimary)),
        if (detail != null)
          Text(detail!, style: TextStyle(color: detailColor, fontSize: 12)),
      ],
    );
  }
}

class _BarRow extends StatelessWidget {
  final String label;
  final double value; // 0..1 (negative mock scores clamp to 0)
  final String trailing;
  const _BarRow(
      {required this.label, required this.value, required this.trailing});

  Color get _color => value >= 0.7
      ? AppColors.success
      : value >= 0.5
          ? AppColors.warning
          : AppColors.danger;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(label,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        color: AppColors.textSoft,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600)),
              ),
              Text(trailing,
                  style: const TextStyle(
                      color: AppColors.textMuted, fontSize: 12.5)),
            ],
          ),
          const SizedBox(height: 5),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              value: value.clamp(0.0, 1.0),
              minHeight: 8,
              backgroundColor: AppColors.tint,
              color: _color,
            ),
          ),
        ],
      ),
    );
  }
}

class _Note extends StatelessWidget {
  final String text;
  const _Note(this.text);

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.tint,
        borderRadius: BorderRadius.circular(AppStyle.radiusMd),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.info_outline_rounded,
              size: 18, color: AppColors.primaryText),
          const SizedBox(width: 8),
          Expanded(
            child: Text(text,
                style: const TextStyle(
                    color: AppColors.textBody, fontSize: 13, height: 1.4)),
          ),
        ],
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  final String text;
  const _Empty(this.text);

  @override
  Widget build(BuildContext context) => Text(text,
      style: const TextStyle(color: AppColors.textMuted, fontSize: 13.5));
}
