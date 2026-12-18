import 'package:flutter_test/flutter_test.dart';
import 'package:gymmane/services/watch_today.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _now = DateTime(2026, 12, 18, 10);
const _today = '2026-12-18';

Map<String, dynamic> _view({
  int built = 1000,
  String day = _today,
  int ml = 1000,
  bool taken = false,
  int? fastStart,
  List<String> acked = const [],
}) =>
    {
      'day': day,
      'built': built,
      'imperial': false,
      'water': {'ml': ml, 'goal': 2500, 'glass': 250, 'big': 500},
      'supps': [
        {
          'id': 's1',
          'name': 'Creatine',
          'dose': '5 g',
          'due': {day: taken, '2026-12-19': false},
        },
      ],
      'shakes': [
        {'id': 'f1', 'name': 'Whey', 'protein': 24.0, 'kcal': 120.0},
      ],
      'fast': {'start': fastStart, 'goalH': 16},
      'weight': {'kg': 80.0, 'lb': false},
      'totals': {'kcal': 1000, 'kcalGoal': 2200, 'protein': 80, 'proteinGoal': 160},
      'acked': acked,
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final today = WatchToday.instance;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await today.reset();
    today.clock = () => _now;
    await today.init();
  });

  tearDown(() => today.reset());

  test('without a view nothing is shown', () {
    expect(today.hasView, isFalse);
    expect(today.waterOn, isFalse);
    expect(today.supps, isEmpty);
    expect(today.totals, isNull);
  });

  test('water adds on top of the view and is published', () {
    today.applyView(_view());
    List<Map<String, dynamic>>? sent;
    today.onPublish = (ops) => sent = ops;
    expect(today.waterMl, 1000);
    today.addWater(250);
    expect(today.waterMl, 1250);
    expect(today.pending, hasLength(1));
    expect(sent, hasLength(1));
    expect(sent!.single['t'], 'water');
    expect(sent!.single['ml'], 250);
    expect(today.waterGoalMl, 2500);
    expect(today.glassMl, 250);
    expect(today.bigMl, 500);
  });

  test('a view that acknowledges an op drops it from the queue', () {
    today.applyView(_view());
    today.addWater(250);
    today.addWater(500);
    final first = today.pending.first['id'] as String;
    today.applyView(_view(built: 2000, ml: 1250, acked: [first]));
    expect(today.pending, hasLength(1));
    expect(today.waterMl, 1750);
    today.applyView(_view(built: 3000, ml: 1750, acked: [first, today.pending.single['id'] as String]));
    expect(today.pending, isEmpty);
    expect(today.waterMl, 1750);
  });

  test('an older view is ignored', () {
    today.applyView(_view(built: 2000, ml: 1500));
    today.applyView(_view(ml: 0));
    expect(today.waterMl, 1500);
  });

  test('a supplement toggles on and off', () {
    today.applyView(_view());
    expect(today.supps.single.name, 'Creatine');
    expect(today.supps.single.taken, isFalse);
    today.toggleSupp('s1');
    expect(today.supps.single.taken, isTrue);
    expect(today.pending.single['day'], _today);
    expect(today.pending.single['taken'], isTrue);
    today.toggleSupp('s1');
    expect(today.supps.single.taken, isFalse);
    expect(today.pending, hasLength(2));
    today.toggleSupp('nope');
    expect(today.pending, hasLength(2));
  });

  test('a shake adds to the totals', () {
    today.applyView(_view());
    expect(today.totals!.kcal, 1000);
    today.addShake('f1');
    expect(today.totals!.kcal, 1120);
    expect(today.totals!.protein, 104);
    expect(today.totals!.kcalGoal, 2200);
    expect(today.totals!.proteinGoal, 160);
    today.addShake('missing');
    expect(today.pending, hasLength(1));
  });

  test('undo takes back the last water or shake', () {
    today.applyView(_view());
    expect(today.canUndo, isFalse);
    expect(today.undoLast(), isFalse);
    today.addWater(250);
    expect(today.canUndo, isTrue);
    expect(today.undoLast(), isTrue);
    expect(today.waterMl, 1000);
    expect(today.canUndo, isFalse);
    final undo = today.pending.last;
    expect(undo['t'], 'undo');
    expect(undo['of'], 'water');
    expect(undo['ml'], 250);
    expect(undo['addAt'], today.pending.first['at']);
    today.addShake('f1');
    expect(today.undoLast(), isTrue);
    expect(today.totals!.kcal, 1000);
    expect(today.pending.last['food'], 'f1');
  });

  test('fasting starts and ends', () {
    today.applyView(_view());
    expect(today.fastOn, isTrue);
    expect(today.fastStart, isNull);
    today.endFast();
    expect(today.pending, isEmpty);
    today.startFast();
    expect(today.fastStart, _now);
    today.startFast();
    expect(today.pending, hasLength(1));
    today.endFast();
    expect(today.fastStart, isNull);
    expect([for (final op in today.pending) op['t']], ['fastStart', 'fastEnd']);
  });

  test('a fast that began before the view can be ended', () {
    final start = _now.subtract(const Duration(hours: 5)).millisecondsSinceEpoch;
    today.applyView(_view(fastStart: start));
    expect(today.fastStart!.millisecondsSinceEpoch, start);
    expect(today.fastGoalHours, 16);
    today.endFast();
    expect(today.fastStart, isNull);
  });

  test('body weight queues in range only', () {
    today.applyView(_view());
    expect(today.lastWeightKg, 80);
    today.logWeight(79.46);
    expect(today.lastWeightKg, 79.46);
    today.logWeight(10);
    today.logWeight(500);
    expect(today.pending, hasLength(1));
    expect(today.pending.single['t'], 'weight');
  });

  test('a view from another day keeps the taps but not the old numbers', () {
    today.applyView(_view(day: '2026-12-17', ml: 2000));
    expect(today.hasView, isTrue);
    expect(today.viewIsToday, isFalse);
    expect(today.waterMl, 0);
    expect(today.supps, isEmpty);
    expect(today.totals, isNull);
    today.addWater(250);
    expect(today.waterMl, 250);
  });

  test('the queue is saved', () async {
    today.applyView(_view());
    today.addWater(250);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('gm_today_ops'), contains(today.pending.single['id'] as String));
    expect(prefs.getString('gm_today_view'), contains(_today));
  });
}
