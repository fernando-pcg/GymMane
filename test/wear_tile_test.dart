import 'package:flutter_test/flutter_test.dart';
import 'package:gymmane/services/watch_today.dart';
import 'package:gymmane/wear/wear_tile.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _now = DateTime(2026, 12, 18, 10);
final _at = _now.millisecondsSinceEpoch;
const _today = '2026-12-18';

Map<String, dynamic> _view({
  String day = _today,
  int built = 1000,
  int ml = 1000,
  bool imperial = false,
  bool water = true,
  bool totals = true,
  List<String> acked = const [],
}) =>
    {
      'day': day,
      'built': built,
      'imperial': imperial,
      if (water) 'water': {'ml': ml, 'goal': 2500, 'glass': 250, 'big': 500},
      'shakes': [
        {'id': 'f1', 'name': 'Whey', 'protein': 24.4, 'kcal': 120.0},
        {'id': 'f2', 'name': 'Other', 'protein': 10.0, 'kcal': 50.0},
      ],
      if (totals) 'totals': {'kcal': 1000, 'kcalGoal': 2200, 'protein': 80, 'proteinGoal': 160},
      'acked': acked,
    };

Map<String, dynamic> _op(String id, String t, {Object? at, Map<String, dynamic> extra = const {}}) =>
    {'id': id, 't': t, 'at': at ?? _at, ...extra};

Map<String, Object?> _payload({Map<String, Object?>? frames}) =>
    NutriTile.payload(WatchToday.instance, dec: ',', cutoff: 3, frames: frames, now: _now);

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

  group('NutriTile.payload', () {
    test('without a view the tile is off', () {
      final p = _payload();
      expect(p['on'], isFalse);
      expect(p['water'], isNull);
      expect(p['protein'], isNull);
      expect(p['frames'], isNull);
      expect(p['day'], _today);
      expect(p['cutoff'], 3);
      expect(p['dec'], ',');
    });

    test('water numbers include the pending ops', () {
      today.applyView(_view());
      today.addWater(250);
      final p = _payload();
      expect(p['on'], isTrue);
      expect(p['water'], {'ml': 1250, 'goal': 2500, 'step': 250, 'mode': 'L'});
    });

    test('oz mode when the view is imperial', () {
      today.applyView(_view(imperial: true));
      expect((_payload()['water'] as Map)['mode'], 'oz');
    });

    test('water off gives null and keeps protein', () {
      today.applyView(_view(water: false));
      final p = _payload();
      expect(p['on'], isTrue);
      expect(p['water'], isNull);
      expect(p['protein'], isNotNull);
    });

    test('both parts off turns the tile off', () {
      today.applyView(_view(water: false, totals: false));
      expect(_payload()['on'], isFalse);
    });

    test('protein is null without totals', () {
      today.applyView(_view(totals: false));
      final p = _payload();
      expect(p['protein'], isNull);
      expect(p['on'], isTrue);
    });

    test('the first shake is the default and protein counts pending shakes', () {
      today.applyView(_view());
      today.addShake('f1');
      final protein = _payload()['protein'] as Map;
      expect(protein['g'], 104);
      expect(protein['goal'], 160);
      expect(protein['shake'], {'id': 'f1', 'name': 'Whey', 'g': 24});
    });

    test('a view from an earlier day shows zero against the goals', () {
      today.applyView(_view(day: '2026-12-17'));
      final p = _payload();
      expect(p['on'], isTrue);
      expect((p['water'] as Map)['ml'], 0);
      final protein = p['protein'] as Map;
      expect(protein['g'], 0);
      expect(protein['goal'], 160);
    });

    test('frames pass through', () {
      today.applyView(_view());
      final frames = <String, Object?>{'water': '/x/water_', 'protein': '/x/protein_', 'n': 20, 'key': 'a#b'};
      expect(_payload(frames: frames)['frames'], frames);
    });
  });

  group('WatchToday.adopt', () {
    test('adds ops that count toward water and totals', () {
      today.applyView(_view());
      today.adopt([
        _op('tile1-$_at-0', 'water', extra: {'ml': 250}),
        _op('tile1-$_at-1', 'shake', extra: {'food': 'f1'}),
      ]);
      expect(today.pending, hasLength(2));
      expect(today.waterMl, 1250);
      expect(today.totals!.protein, 104);
      expect(today.canUndo, isFalse);
    });

    test('publishes once for a batch', () {
      today.applyView(_view());
      var calls = 0;
      List<Map<String, dynamic>>? sent;
      today.onPublish = (ops) {
        calls++;
        sent = ops;
      };
      today.adopt([
        _op('a', 'water', extra: {'ml': 250}),
        _op('b', 'water', extra: {'ml': 250}),
      ]);
      expect(calls, 1);
      expect(sent, hasLength(2));
    });

    test('ignores duplicates and ids already queued', () {
      today.applyView(_view());
      final op = _op('a', 'water', extra: {'ml': 250});
      today.adopt([op, op]);
      expect(today.pending, hasLength(1));
      var calls = 0;
      today.onPublish = (_) => calls++;
      today.adopt([op]);
      expect(today.pending, hasLength(1));
      expect(calls, 0);
      expect(today.waterMl, 1250);
    });

    test('ignores ids the view acknowledged', () {
      today.applyView(_view(acked: ['a']));
      today.adopt([_op('a', 'water', extra: {'ml': 250})]);
      expect(today.pending, isEmpty);
      expect(today.waterMl, 1000);
    });

    test('ignores bad types and fields', () {
      today.applyView(_view());
      var calls = 0;
      today.onPublish = (_) => calls++;
      today.adopt([
        _op('u', 'undo'),
        _op('s', 'supp'),
        _op('', 'water', extra: {'ml': 250}),
        {'id': 5, 't': 'water', 'at': _at, 'ml': 250},
        {'id': 'noat', 't': 'water', 'ml': 250},
        _op('strat', 'water', at: 'now', extra: {'ml': 250}),
      ]);
      expect(today.pending, isEmpty);
      expect(calls, 0);
    });
  });
}
