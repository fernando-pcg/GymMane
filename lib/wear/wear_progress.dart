import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../models/workout.dart';
import '../state/fit_state.dart';
import '../theme/app_colors.dart';
import '../theme/app_theme.dart';
import '../widgets/body_map.dart' show recoveryColor;
import '../widgets/ui_kit.dart' show sentenceCase;
import 'wear_shell.dart';

/// Recovery, this week and the latest workouts. Read-only.
class WearProgress extends StatelessWidget {
  const WearProgress({super.key});

  @override
  Widget build(BuildContext context) {
    final gc = context.gc;
    final overall = fit.overallRecovery();
    final tired = fit.stillRecovering();
    final recent = ([...fit.sessions]..sort((a, b) => b.date.compareTo(a.date))).take(5).toList();
    final prs = fit.prsThisWeek;
    return WearPage(children: [
      Center(
        child: Text(sentenceCase(t.progress),
            style: AppTheme.f(17, weight: FontWeight.w800, color: gc.text, letterSpacing: -0.2)),
      ),
      const SizedBox(height: 10),
      _label(gc, t.recoveryTab),
      Center(
        child: SizedBox(
          width: 76,
          height: 76,
          child: Stack(alignment: Alignment.center, children: [
            SizedBox.expand(
              child: CircularProgressIndicator(
                value: overall / 100,
                strokeWidth: 7,
                strokeCap: StrokeCap.round,
                backgroundColor: gc.bgRaised2,
                color: recoveryColor(gc, overall / 100),
              ),
            ),
            Text('$overall', style: AppTheme.f(21, weight: FontWeight.w800, color: gc.text)),
          ]),
        ),
      ),
      const SizedBox(height: 6),
      Center(
        child: Text(t.recoveryOverall(overall),
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: AppTheme.f(12.5, weight: FontWeight.w700, color: gc.text)),
      ),
      const SizedBox(height: 8),
      if (tired.isEmpty)
        Center(
          child: Text(t.recoveryAllFresh,
              textAlign: TextAlign.center,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: AppTheme.f(11.5, weight: FontWeight.w500, color: gc.textSecondary, height: 1.25)),
        )
      else
        for (final id in tired.take(4)) _row(gc, t.muscle(id), _hours(fit.hoursUntilRecovered(id))),
      const SizedBox(height: 10),
      _label(gc, t.thisWeekTitle),
      _row(gc, t.goalDaysShort(fit.daysDoneThisWeek, fit.weeklyTarget), prs > 0 ? '$prs ${t.prs}' : ''),
      const SizedBox(height: 10),
      _label(gc, t.historyTitle),
      if (recent.isEmpty)
        Center(
          child: Text(t.wearNoWorkouts,
              textAlign: TextAlign.center,
              style: AppTheme.f(12, weight: FontWeight.w600, color: gc.textTertiary)),
        )
      else
        for (final s in recent) _workout(gc, s),
    ]);
  }

  static String _hours(int? h) {
    if (h == null) return '';
    return h < 48 ? '$h h' : '${(h / 24).round()} ${t.unitDays}';
  }

  static String _when(LoggedSession s) {
    final today = todayDate();
    final day = s.dayKey;
    if (day == today) return sentenceCase(t.today);
    if (day == DateTime(today.year, today.month, today.day - 1)) return t.nutritionYesterday;
    return t.shortDate(day);
  }

  Widget _label(GymColors gc, String text) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Center(
          child: Text(sentenceCase(text), style: AppTheme.f(11.5, weight: FontWeight.w600, color: gc.textSecondary)),
        ),
      );

  Widget _row(GymColors gc, String label, String value) => Padding(
        padding: const EdgeInsets.only(bottom: 5),
        child: Container(
          height: 40,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          decoration: BoxDecoration(color: gc.bgRaised, borderRadius: BorderRadius.circular(20)),
          child: Row(children: [
            Expanded(
              child: Text(label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTheme.f(13, weight: FontWeight.w700, color: gc.text)),
            ),
            if (value.isNotEmpty)
              Text(value, style: AppTheme.f(12.5, weight: FontWeight.w700, color: gc.textSecondary)),
          ]),
        ),
      );

  Widget _workout(GymColors gc, LoggedSession s) {
    final meta = [
      _when(s),
      durationLabel(s.durationSec),
      t.setCount(s.shownSetCount),
      if (s.kcalActive != null) t.kcalApprox(s.kcalActive!),
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.only(bottom: 5),
      child: Container(
        constraints: const BoxConstraints(minHeight: 52),
        padding: const EdgeInsets.fromLTRB(16, 8, 14, 8),
        decoration: BoxDecoration(color: gc.bgRaised, borderRadius: BorderRadius.circular(26)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Text(fit.sessionHeading(s),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppTheme.f(14, weight: FontWeight.w700, color: gc.text)),
          Text(meta,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: AppTheme.f(11.5, weight: FontWeight.w500, color: gc.textSecondary)),
        ]),
      ),
    );
  }
}
