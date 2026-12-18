import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gymmane/l10n/l10n.dart';
import 'package:gymmane/services/watch_today.dart';
import 'package:gymmane/state/fit_state.dart';
import 'package:gymmane/wear/wear_app.dart';
import 'package:gymmane/wear/wear_weight_picker.dart';
import 'package:gymmane/widgets/ui_kit.dart' show sentenceCase;
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> _view() {
  final day = WatchToday.dayKey(DateTime.now());
  return {
    'day': day,
    'built': DateTime.now().millisecondsSinceEpoch,
    'imperial': false,
    'water': {'ml': 1250, 'goal': 2500, 'glass': 250, 'big': 500},
    'supps': [
      {
        'id': 's1',
        'name': 'Creatine',
        'dose': '5 g',
        'due': {day: false},
      },
      {
        'id': 's2',
        'name': 'Vitamin D',
        'dose': '',
        'due': {day: true},
      },
    ],
    'shakes': [
      {'id': 'f9', 'name': 'Whey', 'protein': 24.0, 'kcal': 120.0},
    ],
    'fast': {'start': null, 'goalH': 16},
    'weight': {'kg': 81.4, 'lb': false},
    'totals': {'kcal': 1450, 'kcalGoal': 2200, 'protein': 95, 'proteinGoal': 160},
    'acked': <String>[],
  };
}

Future<void> _pump(WidgetTester tester, String route) async {
  tester.view.physicalSize = const Size(454, 454);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  fit.resetRoute('home');
  if (route != 'home') fit.pushRoute(route);
  await tester.pumpWidget(const WearApp());
  await tester.pump();
}

Future<void> _reveal(WidgetTester tester, Finder finder, {double delta = 40}) async {
  for (var i = 0; i < 60 && finder.evaluate().isEmpty; i++) {
    final p = tester.state<ScrollableState>(find.byType(Scrollable).last).position;
    p.jumpTo((p.pixels + delta).clamp(p.minScrollExtent, p.maxScrollExtent));
    await tester.pump();
  }
  await tester.ensureVisible(finder.first);
  await tester.pump();
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await WatchToday.instance.reset();
    fit.saveAndExit();
  });

  tearDown(() async {
    fit.resetRoute('home');
    await WatchToday.instance.reset();
  });

  testWidgets('without a view from the phone it says so', (tester) async {
    await _pump(tester, 'wearToday');
    expect(find.text(t.wearTodayEmpty), findsOneWidget);
    expect(find.byKey(const ValueKey('wear-glass')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('water shows the amount and a glass adds to it', (tester) async {
    WatchToday.instance.applyView(_view());
    await _pump(tester, 'wearToday');
    expect(find.text('1.25 / 2.5 L'), findsOneWidget);
    expect(find.text(t.wearTodayEmpty), findsNothing);
    expect(find.text(t.wearTodayStale), findsNothing);

    await tester.tap(find.byKey(const ValueKey('wear-glass')));
    await tester.pump();
    expect(find.text('1.5 / 2.5 L'), findsOneWidget);
    expect(WatchToday.instance.pending.single['t'], 'water');

    await tester.tap(find.byKey(const ValueKey('wear-big')));
    await tester.pump();
    expect(find.text('2 / 2.5 L'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('wear-undo')));
    await tester.pump();
    expect(find.text('1.5 / 2.5 L'), findsOneWidget);
    expect(find.byKey(const ValueKey('wear-undo')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a supplement is marked with a tap', (tester) async {
    WatchToday.instance.applyView(_view());
    await _pump(tester, 'wearToday');
    final row = find.byKey(const ValueKey('wear-supp-s1'));
    await _reveal(tester, row);
    expect(WatchToday.instance.supps.firstWhere((s) => s.id == 's1').taken, isFalse);
    await tester.tap(row);
    await tester.pump();
    expect(WatchToday.instance.supps.firstWhere((s) => s.id == 's1').taken, isTrue);
    expect(WatchToday.instance.pending.single['t'], 'supp');
    expect(tester.takeException(), isNull);
  });

  testWidgets('shakes, fasting, weight and totals sit lower in the page', (tester) async {
    WatchToday.instance.applyView(_view());
    await _pump(tester, 'wearToday');

    final shake = find.byKey(const ValueKey('wear-shake-f9'));
    await _reveal(tester, shake);
    await tester.tap(shake);
    await tester.pump();
    expect(WatchToday.instance.totals!.protein, 95 + 24);

    final fast = find.byKey(const ValueKey('wear-fast-start'));
    await _reveal(tester, fast);
    await tester.tap(fast);
    await tester.pump();
    expect(WatchToday.instance.fastStart, isNotNull);
    expect(find.byKey(const ValueKey('wear-fast-end')), findsOneWidget);

    final weight = find.byKey(const ValueKey('wear-weight'));
    await _reveal(tester, weight);
    expect(find.text('81.4 kg'), findsOneWidget);
    await tester.tap(weight);
    await _settle(tester);
    expect(find.byType(WearWeightPicker), findsOneWidget);
    await tester.tap(find.text(sentenceCase(t.done)).last);
    await _settle(tester);
    expect(find.byType(WearWeightPicker), findsNothing);
    expect(WatchToday.instance.pending.last['t'], 'weight');
    expect(WatchToday.instance.lastWeightKg, closeTo(81.4, 0.001));

    await _reveal(tester, find.textContaining('/ 2200 kcal'));
    expect(find.textContaining('/ 2200 kcal'), findsOneWidget);
    expect(find.text('119 / 160 g'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a view from another day is flagged as old', (tester) async {
    final old = _view()..['day'] = '2000-01-01';
    WatchToday.instance.applyView(old);
    await _pump(tester, 'wearToday');
    expect(find.text(t.wearTodayStale), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('home offers Today and Progress and sums the day up', (tester) async {
    WatchToday.instance.applyView(_view());
    await _pump(tester, 'home');
    final today = find.text(t.wearToday);
    await _reveal(tester, today);
    expect(today, findsOneWidget);
    expect(find.text('1.25 / 2.5 L · 1/2'), findsOneWidget);
    await _reveal(tester, find.text(sentenceCase(t.progress)));
    expect(find.text(sentenceCase(t.progress)), findsOneWidget);

    await tester.tap(find.text(sentenceCase(t.progress)));
    await _settle(tester);
    expect(fit.route, 'wearProgress');
    fit.popRoute();
    await _settle(tester);
    expect(fit.route, 'home');

    await _reveal(tester, today);
    await tester.tap(today);
    await _settle(tester);
    expect(fit.route, 'wearToday');
    expect(find.byKey(const ValueKey('wear-glass')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
