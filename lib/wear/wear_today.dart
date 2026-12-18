import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

import '../l10n/l10n.dart';
import '../services/watch_today.dart';
import '../state/fit_state.dart';
import '../theme/app_colors.dart';
import '../theme/app_theme.dart';
import '../widgets/ui_kit.dart' show sentenceCase;
import 'wear_shell.dart';
import 'wear_weight_picker.dart';

const _lbPerKg = 2.20462;

String _waterValue(int ml, bool imperial) =>
    imperial ? '${(ml / 29.5735).round()}' : fmt((ml / 10).round() / 100);

String _waterUnit(bool imperial) => imperial ? 'fl oz' : 'L';

String _waterAmount(int ml, bool imperial) => imperial ? '${(ml / 29.5735).round()} fl oz' : '$ml ml';

/// The one-line summary under the Today button on the home screen, or null.
String? wearTodaySummary() {
  final w = WatchToday.instance;
  if (!w.hasView) return null;
  final parts = <String>[];
  if (w.waterOn && w.waterGoalMl > 0) {
    parts.add('${_waterValue(w.waterMl, w.imperial)} / ${_waterValue(w.waterGoalMl, w.imperial)} ${_waterUnit(w.imperial)}');
  }
  final supps = w.supps;
  if (supps.isNotEmpty) parts.add('${supps.where((s) => s.taken).length}/${supps.length}');
  return parts.isEmpty ? null : parts.join(' · ');
}

class WearToday extends StatelessWidget {
  const WearToday({super.key});

  @override
  Widget build(BuildContext context) {
    final gc = context.gc;
    return ListenableBuilder(
      listenable: WatchToday.instance,
      builder: (context, _) {
        final w = WatchToday.instance;
        final heading = Center(
          child: Text(sentenceCase(t.wearToday),
              style: AppTheme.f(17, weight: FontWeight.w800, color: gc.text, letterSpacing: -0.2)),
        );
        final supps = w.supps;
        final shakes = w.shakes;
        final totals = w.totals;
        final any = w.waterOn || supps.isNotEmpty || shakes.isNotEmpty || w.fastOn || w.weightOn || totals != null;
        if (!w.hasView || !any) {
          return WearPage(children: [
            heading,
            const SizedBox(height: 14),
            Center(
              child: Text(w.hasView && !w.viewIsToday ? t.wearTodayStale : t.wearTodayEmpty,
                  textAlign: TextAlign.center,
                  style: AppTheme.f(12.5, weight: FontWeight.w600, color: gc.textSecondary, height: 1.3)),
            ),
          ]);
        }
        return WearPage(children: [
          heading,
          if (!w.viewIsToday) ...[
            const SizedBox(height: 4),
            Center(
              child: Text(t.wearTodayStale,
                  textAlign: TextAlign.center,
                  style: AppTheme.f(11, weight: FontWeight.w600, color: gc.warn, height: 1.25)),
            ),
          ],
          const SizedBox(height: 10),
          if (w.waterOn) ..._water(gc, w),
          if (w.canUndo) _TextAction(label: t.undo, onTap: w.undoLast),
          if (supps.isNotEmpty) ...[
            _label(gc, t.supplementsLabel),
            for (final s in supps) _SuppRow(supp: s, onTap: () => w.toggleSupp(s.id)),
            const SizedBox(height: 8),
          ],
          if (shakes.isNotEmpty) ...[
            for (final s in shakes) ...[
              WearButton(
                key: ValueKey('wear-shake-${s.id}'),
                label: '+ ${s.name} · ${s.protein.round()} g',
                height: 44,
                keepCase: true,
                onTap: () => w.addShake(s.id),
              ),
              const SizedBox(height: 6),
            ],
            const SizedBox(height: 2),
          ],
          if (w.fastOn) ..._fast(gc, w),
          if (w.weightOn) ..._weight(context, gc, w),
          if (totals != null) ...[
            _stat(gc, t.kcalLabel, _of(totals.kcal, totals.kcalGoal, 'kcal')),
            _stat(gc, t.macroProtein, _of(totals.protein, totals.proteinGoal, 'g')),
          ],
        ]);
      },
    );
  }

  static String _of(int value, int goal, String unit) => goal > 0 ? '$value / $goal $unit' : '$value $unit';

  List<Widget> _water(GymColors gc, WatchToday w) {
    final imp = w.imperial;
    final goal = w.waterGoalMl;
    final pct = goal <= 0 ? 0.0 : (w.waterMl / goal).clamp(0.0, 1.0);
    return [
      _label(gc, t.waterLabel),
      Center(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            goal > 0
                ? '${_waterValue(w.waterMl, imp)} / ${_waterValue(goal, imp)} ${_waterUnit(imp)}'
                : '${_waterValue(w.waterMl, imp)} ${_waterUnit(imp)}',
            maxLines: 1,
            style: AppTheme.f(20, weight: FontWeight.w800, color: gc.text, height: 1.1),
          ),
        ),
      ),
      const SizedBox(height: 6),
      ClipRRect(
        borderRadius: BorderRadius.circular(100),
        child: LinearProgressIndicator(
          value: pct,
          minHeight: 6,
          backgroundColor: gc.bgRaised2,
          color: pct >= 1 ? gc.sage : gc.accent,
        ),
      ),
      const SizedBox(height: 8),
      Row(children: [
        Expanded(
          child: WearButton(
            key: const ValueKey('wear-glass'),
            label: '${t.wearWaterGlass} ${_waterAmount(w.glassMl, imp)}',
            height: 44,
            keepCase: true,
            onTap: () => w.addWater(w.glassMl),
          ),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: WearButton(
            key: const ValueKey('wear-big'),
            label: '${t.wearWaterBig} ${_waterAmount(w.bigMl, imp)}',
            height: 44,
            keepCase: true,
            onTap: () => w.addWater(w.bigMl),
          ),
        ),
      ]),
      const SizedBox(height: 6),
    ];
  }

  List<Widget> _fast(GymColors gc, WatchToday w) {
    final start = w.fastStart;
    return [
      if (start != null) ...[
        _FastClock(start: start, goalHours: w.fastGoalHours),
        const SizedBox(height: 6),
        WearButton(
          key: const ValueKey('wear-fast-end'),
          label: t.fastEnd,
          icon: PhosphorIconsFill.stop,
          height: 44,
          onTap: w.endFast,
        ),
      ] else
        WearButton(
          key: const ValueKey('wear-fast-start'),
          label: t.fastStart,
          icon: PhosphorIconsFill.play,
          height: 44,
          onTap: w.startFast,
        ),
      const SizedBox(height: 8),
    ];
  }

  List<Widget> _weight(BuildContext context, GymColors gc, WatchToday w) {
    final kg = w.lastWeightKg;
    final lb = w.weightLb;
    final shown = kg == null ? null : (lb ? kg * _lbPerKg : kg);
    return [
      _label(gc, t.bodyweightLabel),
      WearButton(
        key: const ValueKey('wear-weight'),
        label: shown == null ? t.addWeightAction : '${fmt((shown * 10).round() / 10)} ${lb ? 'lb' : 'kg'}',
        icon: PhosphorIconsRegular.scales,
        height: 44,
        keepCase: true,
        onTap: () => showWearBodyWeightPicker(
          context,
          shownKg: kg ?? fit.profile.weightKg,
          lb: lb,
          onPick: w.logWeight,
        ),
      ),
      const SizedBox(height: 10),
    ];
  }

  Widget _label(GymColors gc, String text) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Center(
          child: Text(sentenceCase(text), style: AppTheme.f(11.5, weight: FontWeight.w600, color: gc.textSecondary)),
        ),
      );

  Widget _stat(GymColors gc, String label, String value) => Padding(
        padding: const EdgeInsets.only(bottom: 5),
        child: Container(
          height: 40,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          decoration: BoxDecoration(color: gc.bgRaised, borderRadius: BorderRadius.circular(20)),
          child: Row(children: [
            Expanded(
              child: Text(sentenceCase(label),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTheme.f(12, weight: FontWeight.w600, color: gc.textSecondary)),
            ),
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(value, maxLines: 1, style: AppTheme.f(13.5, weight: FontWeight.w800, color: gc.text)),
              ),
            ),
          ]),
        ),
      );
}

class _TextAction extends StatelessWidget {
  const _TextAction({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final gc = context.gc;
    return Semantics(
      button: true,
      label: label,
      child: GestureDetector(
        key: const ValueKey('wear-undo'),
        behavior: HitTestBehavior.opaque,
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        child: SizedBox(
          height: 40,
          child: Center(
            child: Text(sentenceCase(label), style: AppTheme.f(13, weight: FontWeight.w600, color: gc.textSecondary)),
          ),
        ),
      ),
    );
  }
}

class _SuppRow extends StatelessWidget {
  const _SuppRow({required this.supp, required this.onTap});

  final WatchSupp supp;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final gc = context.gc;
    return Padding(
      padding: const EdgeInsets.only(bottom: 5),
      child: Semantics(
        button: true,
        checked: supp.taken,
        label: supp.name,
        child: GestureDetector(
          key: ValueKey('wear-supp-${supp.id}'),
          behavior: HitTestBehavior.opaque,
          onTap: () {
            HapticFeedback.selectionClick();
            onTap();
          },
          child: Container(
            constraints: const BoxConstraints(minHeight: 46),
            padding: const EdgeInsets.fromLTRB(16, 6, 12, 6),
            decoration: BoxDecoration(
              color: supp.taken ? gc.sageSoft : gc.bgRaised,
              borderRadius: BorderRadius.circular(23),
            ),
            child: Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  Text(supp.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTheme.f(14, weight: FontWeight.w700, color: gc.text)),
                  if (supp.dose.isNotEmpty)
                    Text(supp.dose,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTheme.f(11.5, weight: FontWeight.w500, color: gc.textSecondary)),
                ]),
              ),
              const SizedBox(width: 8),
              Container(
                width: 22,
                height: 22,
                decoration: BoxDecoration(
                  color: supp.taken ? gc.sage : Colors.transparent,
                  shape: BoxShape.circle,
                  border: Border.all(color: supp.taken ? gc.sage : gc.textTertiary, width: 1.6),
                ),
                child: supp.taken ? const Icon(PhosphorIconsBold.check, size: 12, color: Colors.white) : null,
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

class _FastClock extends StatefulWidget {
  const _FastClock({required this.start, required this.goalHours});

  final DateTime start;
  final int goalHours;

  @override
  State<_FastClock> createState() => _FastClockState();
}

class _FastClockState extends State<_FastClock> {
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final gc = context.gc;
    final left = DateTime.now().difference(widget.start);
    final mins = left.isNegative ? 0 : left.inMinutes;
    final reached = mins >= widget.goalHours * 60;
    return Center(
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          '${mins ~/ 60}:${(mins % 60).toString().padLeft(2, '0')} / ${t.fastHours(widget.goalHours)}',
          maxLines: 1,
          style: AppTheme.f(20, weight: FontWeight.w800, color: reached ? gc.sage : gc.text, height: 1.1)
              .copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
        ),
      ),
    );
  }
}
