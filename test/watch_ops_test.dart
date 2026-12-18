import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gymmane/models/nutrition.dart';
import 'package:gymmane/services/food_library.dart';
import 'package:gymmane/services/local_store.dart';
import 'package:gymmane/state/fit_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

String _dk(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

int _ms(DateTime d) => d.millisecondsSinceEpoch;

Map<String, dynamic> _op(String id, String t, [Map<String, dynamic> extra = const {}, DateTime? at]) =>
    {'id': id, 't': t, 'at': _ms(at ?? DateTime.now()), ...extra};

const _whey = Macros(kcal: 120, protein: 24, carbs: 3, fat: 1.5);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    FoodLibrary.parse(File('assets/data/foods.tsv').readAsStringSync());
    FoodLibrary.parseDishes(File('assets/data/dishes.tsv').readAsStringSync());
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await Store.instance.init();
    fit.resetAllData();
    fit.setUnits('kg');
    for (final t in [Tracker.water, Tracker.shake, Tracker.supplements, Tracker.weight, Tracker.calories, Tracker.fasting]) {
      fit.setTracker(t, true);
    }
  });

  group('watchView', () {
    test('has every key and can be encoded', () {
      final v = fit.watchView();
      expect(
        v.keys.toSet(),
        {'day', 'built', 'imperial', 'water', 'supps', 'shakes', 'fast', 'weight', 'totals', 'acked'},
      );
      expect(v['day'], _dk(todayDate()));
      expect(v['imperial'], isFalse);
      expect(v['acked'], isEmpty);
      expect(() => jsonEncode(v), returnsNormally);
    });

    test('water, totals, weight and fasting come from the state', () {
      fit.addWater(500);
      fit.logQuick('Pollo', const Macros(kcal: 640, protein: 48));
      fit.addBodyweight(81.4);
      fit.startFast(at: DateTime.now().subtract(const Duration(hours: 3)));
      final v = fit.watchView();
      final goals = fit.goalsFor(todayDate());
      final water = v['water'] as Map;
      expect(water['ml'], 500);
      expect(water['goal'], goals.waterMl);
      expect(water['glass'], goals.glassMl);
      expect(water['big'], 500);
      final totals = v['totals'] as Map;
      expect(totals['kcal'], 640);
      expect(totals['protein'], 48);
      expect(totals['kcalGoal'], fit.kcalBudgetOn(todayDate()));
      expect(totals['proteinGoal'], goals.protein);
      expect((v['weight'] as Map)['kg'], 81.4);
      expect((v['weight'] as Map)['lb'], isFalse);
      expect((v['fast'] as Map)['start'], _ms(fit.fastStart!));
      expect((v['fast'] as Map)['goalH'], fit.fastGoalHours);
    });

    test('supplements list the next seven days with their taken state', () {
      final s = fit.addSupplement('Creatine', dose: '5 g')!;
      fit.takeSupplementsOn(todayDate(), [s.id]);
      final supps = (fit.watchView()['supps'] as List).cast<Map<String, dynamic>>();
      final mine = supps.firstWhere((e) => e['id'] == s.id);
      expect(mine['name'], 'Creatine');
      expect(mine['dose'], '5 g');
      final due = (mine['due'] as Map).cast<String, bool>();
      expect(due.length, 7);
      expect(due[_dk(todayDate())], isTrue);
      expect(due[_dk(shiftDays(todayDate(), 1))], isFalse);
    });

    test('shakes put the main one first and stop at four', () {
      final foods = [for (var i = 0; i < 6; i++) fit.saveFood(name: 'Shake $i', macros: _whey)];
      for (final f in foods) {
        fit.setShakeTag(f.id, true);
      }
      fit.setShakeFood(foods[4].id);
      final shakes = (fit.watchView()['shakes'] as List).cast<Map<String, dynamic>>();
      expect(shakes, hasLength(4));
      expect(shakes.first['id'], foods[4].id);
      expect(shakes.first['protein'], 24.0);
      expect(shakes.first['kcal'], 120.0);
    });

    test('a tracker that is off leaves its part empty', () {
      fit.addSupplement('Creatine');
      final food = fit.saveFood(name: 'Whey', macros: _whey);
      fit.setShakeTag(food.id, true);
      fit.setTracker(Tracker.water, false);
      fit.setTracker(Tracker.supplements, false);
      fit.setTracker(Tracker.shake, false);
      fit.setTracker(Tracker.fasting, false);
      fit.setTracker(Tracker.weight, false);
      fit.setTracker(Tracker.calories, false);
      final v = fit.watchView();
      expect(v['water'], isNull);
      expect(v['supps'], isEmpty);
      expect(v['shakes'], isEmpty);
      expect(v['fast'], isNull);
      expect(v['weight'], isNull);
      expect(v['totals'], isNull);
    });

    test('with the nutrition beta off everything is empty', () {
      fit.addSupplement('Creatine');
      fit.setNutritionBeta(false);
      final v = fit.watchView();
      expect(v['water'], isNull);
      expect(v['supps'], isEmpty);
      expect(v['shakes'], isEmpty);
      expect(v['fast'], isNull);
      expect(v['weight'], isNull);
      expect(v['totals'], isNull);
    });

    test('acked lists the ledger, at most the last 100', () {
      fit.applyWatchOps([for (var i = 0; i < 130; i++) _op('u$i', 'unknown')]);
      final acked = (fit.watchView()['acked'] as List).cast<String>();
      expect(acked, hasLength(100));
      expect(acked.first, 'u30');
      expect(acked.last, 'u129');
    });
  });

  group('applyWatchOps', () {
    test('water is added once however many times the op arrives', () {
      final op = _op('a-1', 'water', {'ml': 250});
      expect(fit.applyWatchOps([op]), ['a-1']);
      expect(fit.applyWatchOps([op]), ['a-1']);
      expect(fit.applyWatchOps([op, op]), ['a-1', 'a-1']);
      expect(fit.waterOn(todayDate()), 250);
      expect(fit.watchOps, ['a-1']);
    });

    test('water keeps its tap time and ignores days out of range', () {
      final at = DateTime.now().subtract(const Duration(minutes: 5));
      fit.applyWatchOps([
        _op('a-1', 'water', {'ml': 300}, at),
        _op('a-2', 'water', {'ml': 300}, DateTime.now().subtract(const Duration(days: 10))),
        _op('a-3', 'water', {'ml': 0}),
        _op('a-4', 'water', {'ml': 99999}),
      ]);
      expect(fit.waterLog.map((w) => w.ml), [300, 5000]);
      expect(_ms(fit.waterLog.first.at), _ms(at));
      expect(fit.watchOps, containsAll(['a-1', 'a-2', 'a-3', 'a-4']));
    });

    test('a batch saves and notifies once', () {
      var calls = 0;
      void count() => calls++;
      fit.addListener(count);
      fit.applyWatchOps([for (var i = 0; i < 5; i++) _op('a-$i', 'water', {'ml': 100})]);
      fit.removeListener(count);
      expect(calls, 1);
      expect(fit.waterOn(todayDate()), 500);
    });

    test('a supplement is taken and put back with its stock', () {
      final s = fit.addSupplement('Creatine', stock: 10)!;
      final day = _dk(todayDate());
      Map<String, dynamic> supp(String id, bool taken) => _op(id, 'supp', {'supp': s.id, 'day': day, 'taken': taken});
      double? stock() => fit.supplements.firstWhere((e) => e.id == s.id).stock;
      fit.applyWatchOps([supp('a-1', true)]);
      expect(fit.supplementsTaken[day], contains(s.id));
      expect(stock(), 9);
      fit.applyWatchOps([supp('a-2', true)]);
      expect(stock(), 9);
      fit.applyWatchOps([supp('a-3', false)]);
      expect(fit.supplementsTaken[day], isNull);
      expect(stock(), 10);
      fit.applyWatchOps([_op('a-4', 'supp', {'supp': 'gone', 'day': day, 'taken': true})]);
      expect(fit.supplementsTaken[day], isNull);
    });

    test('setSupplementTaken is a no-op when already in that state', () {
      final s = fit.addSupplement('Creatine', stock: 10)!;
      final day = _dk(todayDate());
      fit.setSupplementTaken(s.id, day, true);
      fit.setSupplementTaken(s.id, day, true);
      expect(fit.supplements.single.stock, 9);
      fit.setSupplementTaken(s.id, day, false);
      fit.setSupplementTaken(s.id, day, false);
      expect(fit.supplements.single.stock, 10);
    });

    test('a shake is logged like the home widget does', () {
      final food = fit.saveFood(name: 'Whey', macros: _whey);
      final at = DateTime.now().subtract(const Duration(minutes: 2));
      fit.applyWatchOps([
        _op('a-1', 'shake', {'food': food.id}, at),
        _op('a-2', 'shake', {'food': 'missing'}),
        _op('a-3', 'shake', {'food': food.id}, DateTime.now().subtract(const Duration(days: 9))),
      ]);
      expect(fit.foodLog, hasLength(1));
      expect(fit.foodLog.single.foodId, food.id);
      expect(_ms(fit.foodLog.single.at), _ms(at));
      expect(fit.totalOn(todayDate()).protein, 24);
    });

    test('fasting starts at the tap time and ends once', () {
      final start = DateTime.now().subtract(const Duration(hours: 3));
      final end = DateTime.now().subtract(const Duration(hours: 1));
      fit.applyWatchOps([_op('a-1', 'fastStart', const {}, start)]);
      expect(_ms(fit.fastStart!), _ms(start));
      fit.applyWatchOps([_op('a-2', 'fastStart', const {}, DateTime.now())]);
      expect(_ms(fit.fastStart!), _ms(start));
      fit.applyWatchOps([_op('a-3', 'fastEnd', const {}, end)]);
      expect(fit.fasting, isFalse);
      expect(_ms(fit.fasts.single.start), _ms(start));
      expect(_ms(fit.fasts.single.end), _ms(end));
      fit.applyWatchOps([_op('a-4', 'fastEnd')]);
      expect(fit.fasts, hasLength(1));
    });

    test('ending a fast before it began ends it at the start', () {
      final start = DateTime.now().subtract(const Duration(hours: 2));
      fit.startFast(at: start);
      fit.endFast(at: start.subtract(const Duration(hours: 1)));
      expect(fit.fasting, isFalse);
      expect(fit.fasts, isEmpty);
    });

    test('weight only moves the profile when it is the newest', () {
      fit.applyWatchOps([_op('a-1', 'weight', {'kg': 81.5})]);
      expect(fit.latestBodyweight!.kg, 81.5);
      expect(fit.profile.weightKg, 81.5);
      fit.applyWatchOps([_op('a-2', 'weight', {'kg': 90.0}, DateTime.now().subtract(const Duration(days: 3)))]);
      expect(fit.bodyweight, hasLength(2));
      expect(fit.latestBodyweight!.kg, 81.5);
      expect(fit.profile.weightKg, 81.5);
      fit.applyWatchOps([_op('a-3', 'weight', {'kg': 10.0}), _op('a-4', 'weight', {'kg': 500.0})]);
      expect(fit.bodyweight, hasLength(2));
    });

    test('undo removes the water or the shake it points at', () {
      final food = fit.saveFood(name: 'Whey', macros: _whey);
      final at = DateTime.now().subtract(const Duration(minutes: 3));
      fit.applyWatchOps([
        _op('a-1', 'water', {'ml': 250}, at),
        _op('a-2', 'water', {'ml': 250}),
        _op('a-3', 'shake', {'food': food.id}, at),
      ]);
      expect(fit.waterLog, hasLength(2));
      fit.applyWatchOps([
        _op('a-4', 'undo', {'of': 'water', 'addAt': _ms(at), 'ml': 500}),
        _op('a-5', 'undo', {'of': 'water', 'addAt': _ms(at), 'ml': 250}),
        _op('a-6', 'undo', {'of': 'shake', 'addAt': _ms(at), 'food': 'other'}),
      ]);
      expect(fit.waterLog, hasLength(1));
      expect(_ms(fit.waterLog.single.at), isNot(_ms(at)));
      expect(fit.foodLog, hasLength(1));
      fit.applyWatchOps([_op('a-7', 'undo', {'of': 'shake', 'addAt': _ms(at), 'food': food.id})]);
      expect(fit.foodLog, isEmpty);
    });

    test('unknown ops are recorded and do nothing', () {
      expect(fit.applyWatchOps([_op('a-1', 'teleport'), {'t': 'water', 'ml': 5}]), ['a-1']);
      expect(fit.watchOps, ['a-1']);
      expect(fit.waterLog, isEmpty);
    });

    test('the ledger survives a save and load, and is capped at 200', () {
      fit.applyWatchOps([for (var i = 0; i < 230; i++) _op('u$i', 'unknown')]);
      expect(fit.watchOps, hasLength(200));
      expect(fit.watchOps.first, 'u30');
      fit.applyWatchOps([_op('a-1', 'water', {'ml': 250})]);
      final saved = jsonDecode(jsonEncode(fit.nutritionJson())) as Map<String, dynamic>;
      expect(saved['watchOps'], hasLength(200));
      fit.loadNutrition(saved);
      expect(fit.watchOps, hasLength(200));
      expect(fit.watchOps.last, 'a-1');
      fit.applyWatchOps([_op('a-1', 'water', {'ml': 250})]);
      expect(fit.waterLog, hasLength(1));
    });
  });
}
