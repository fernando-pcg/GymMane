import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/day_clock.dart';

/// A supplement due today, as the watch shows it.
class WatchSupp {
  const WatchSupp({required this.id, required this.name, required this.dose, required this.taken});

  final String id;
  final String name;
  final String dose;
  final bool taken;
}

/// A protein shake the watch can log with one tap.
class WatchShake {
  const WatchShake({required this.id, required this.name, required this.protein, required this.kcal});

  final String id;
  final String name;
  final double protein;
  final double kcal;
}

/// The watch's side of the Today panel (see WATCH_TODAY.md).
///
/// The phone owns nutrition data and sends a small view of today. The watch
/// never edits that data: every tap becomes an op in a durable queue, shown on
/// top of the last view, and sent to the phone until a view acknowledges it.
class WatchToday extends ChangeNotifier {
  WatchToday._();

  static final WatchToday instance = WatchToday._();

  static const _viewKey = 'gm_today_view';
  static const _opsKey = 'gm_today_ops';
  static const _seqKey = 'gm_today_seq';
  static const _lastKey = 'gm_today_last';
  static const _devKey = 'gm_today_dev';

  Map<String, dynamic>? _view;
  final List<Map<String, dynamic>> _ops = [];
  int _seq = 0;
  String _dev = '';
  Map<String, dynamic>? _lastAdd;
  bool _loaded = false;

  /// Set by PeerLink on the watch: sends the whole pending queue.
  void Function(List<Map<String, dynamic>> ops)? onPublish;

  @visibleForTesting
  DateTime Function() clock = DateTime.now;

  Future<void> init() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final view = _decodeMap(prefs.getString(_viewKey));
      if (view != null) _view = view;
      final ops = prefs.getString(_opsKey);
      if (ops != null) {
        final list = jsonDecode(ops);
        if (list is List) {
          _ops
            ..clear()
            ..addAll(list.whereType<Map>().map((m) => Map<String, dynamic>.from(m)));
        }
      }
      _seq = prefs.getInt(_seqKey) ?? 0;
      _lastAdd = _decodeMap(prefs.getString(_lastKey));
      var dev = prefs.getString(_devKey) ?? '';
      if (dev.isEmpty) {
        final rng = Random.secure();
        dev = List.generate(8, (_) => rng.nextInt(16).toRadixString(16)).join();
        await prefs.setString(_devKey, dev);
      }
      _dev = dev;
    } catch (e) {
      debugPrint('WatchToday init: $e');
    }
    if (_dev.isEmpty) _dev = DateTime.now().microsecondsSinceEpoch.toRadixString(16);
    notifyListeners();
  }

  static Map<String, dynamic>? _decodeMap(String? s) {
    if (s == null || s.isEmpty) return null;
    try {
      final m = jsonDecode(s);
      return m is Map ? Map<String, dynamic>.from(m) : null;
    } catch (_) {
      return null;
    }
  }

  static String dayKey(DateTime at) {
    final d = dayOf(at);
    return '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  }

  String get _today => dayKey(clock());

  bool _isToday(Object? ms) => ms is num && dayKey(DateTime.fromMillisecondsSinceEpoch(ms.toInt())) == _today;

  Map<String, dynamic>? _part(String key) {
    final v = _view?[key];
    return v is Map ? Map<String, dynamic>.from(v) : null;
  }

  List<Map<String, dynamic>> _list(String key) => [
        for (final e in (_view?[key] as List?) ?? const [])
          if (e is Map) Map<String, dynamic>.from(e),
      ];

  static int _int(Object? v) => (v as num?)?.toInt() ?? 0;

  static double _double(Object? v) => (v as num?)?.toDouble() ?? 0;

  /// Applies a view from the phone. A view older than the current one is
  /// ignored; ops it acknowledges leave the queue.
  void applyView(Map<String, dynamic> view) {
    final built = _int(view['built']);
    if (_view != null && built < _int(_view!['built'])) return;
    _view = view;
    final acked = {for (final id in (view['acked'] as List?) ?? const []) '$id'};
    final before = _ops.length;
    _ops.removeWhere((op) => acked.contains(op['id']));
    _save();
    if (_ops.length != before) onPublish?.call(pending);
    notifyListeners();
  }

  List<Map<String, dynamic>> get pending => [for (final op in _ops) Map<String, dynamic>.from(op)];

  bool get hasView => _view != null;

  DateTime? get viewBuilt {
    final built = _view?['built'];
    return built is num ? DateTime.fromMillisecondsSinceEpoch(built.toInt()) : null;
  }

  bool get viewIsToday => _view != null && _view!['day'] == _today;

  bool get imperial => _view?['imperial'] == true;

  // Water ---------------------------------------------------------------

  bool get waterOn => _part('water') != null;

  int get waterMl {
    var ml = viewIsToday ? _int(_part('water')?['ml']) : 0;
    for (final op in _ops) {
      if (op['t'] == 'water' && _isToday(op['at'])) ml += _int(op['ml']);
      if (op['t'] == 'undo' && op['of'] == 'water' && _isToday(op['addAt'])) ml -= _int(op['ml']);
    }
    return max(0, ml);
  }

  int get waterGoalMl => _int(_part('water')?['goal']);

  int get glassMl {
    final g = _int(_part('water')?['glass']);
    return g > 0 ? g : 250;
  }

  int get bigMl {
    final b = _int(_part('water')?['big']);
    return b > 0 ? b : (imperial ? 473 : 500);
  }

  // Supplements -----------------------------------------------------------

  List<WatchSupp> get supps {
    final today = _today;
    final out = <WatchSupp>[];
    for (final s in _list('supps')) {
      final due = s['due'];
      if (due is! Map || !due.containsKey(today)) continue;
      final id = '${s['id'] ?? ''}';
      if (id.isEmpty) continue;
      var taken = due[today] == true;
      for (final op in _ops) {
        if (op['t'] == 'supp' && op['supp'] == id && op['day'] == today) taken = op['taken'] == true;
      }
      out.add(WatchSupp(id: id, name: '${s['name'] ?? ''}', dose: '${s['dose'] ?? ''}', taken: taken));
    }
    return out;
  }

  // Shakes ------------------------------------------------------------------

  List<WatchShake> get shakes => [
        for (final s in _list('shakes'))
          if ('${s['id'] ?? ''}'.isNotEmpty)
            WatchShake(
              id: '${s['id']}',
              name: '${s['name'] ?? ''}',
              protein: _double(s['protein']),
              kcal: _double(s['kcal']),
            ),
      ];

  // Fasting -----------------------------------------------------------------

  bool get fastOn => _part('fast') != null;

  DateTime? get fastStart {
    final fast = _part('fast');
    if (fast == null) return null;
    final start = fast['start'];
    DateTime? at = start is num ? DateTime.fromMillisecondsSinceEpoch(start.toInt()) : null;
    for (final op in _ops) {
      if (op['t'] == 'fastStart') at = DateTime.fromMillisecondsSinceEpoch(_int(op['at']));
      if (op['t'] == 'fastEnd') at = null;
    }
    return at;
  }

  int get fastGoalHours {
    final h = _int(_part('fast')?['goalH']);
    return h > 0 ? h : 16;
  }

  // Body weight -------------------------------------------------------------

  bool get weightOn => _part('weight') != null;

  bool get weightLb => _part('weight')?['lb'] == true;

  double? get lastWeightKg {
    for (final op in _ops.reversed) {
      if (op['t'] == 'weight') return _double(op['kg']);
    }
    final kg = _part('weight')?['kg'];
    return kg is num ? kg.toDouble() : null;
  }

  // Totals --------------------------------------------------------------------

  ({int kcal, int kcalGoal, int protein, int proteinGoal})? get totals {
    final totals = _part('totals');
    if (totals == null || !viewIsToday) return null;
    var kcal = _double(totals['kcal']);
    var protein = _double(totals['protein']);
    final byId = {for (final s in shakes) s.id: s};
    for (final op in _ops) {
      if (op['t'] == 'shake' && _isToday(op['at'])) {
        final s = byId[op['food']];
        if (s != null) {
          kcal += s.kcal;
          protein += s.protein;
        }
      }
      if (op['t'] == 'undo' && op['of'] == 'shake' && _isToday(op['addAt'])) {
        final s = byId[op['food']];
        if (s != null) {
          kcal -= s.kcal;
          protein -= s.protein;
        }
      }
    }
    return (
      kcal: max(0, kcal.round()),
      kcalGoal: _int(totals['kcalGoal']),
      protein: max(0, protein.round()),
      proteinGoal: _int(totals['proteinGoal']),
    );
  }

  /// The protein goal from the last view, even when that view is from an
  /// earlier day; null when totals are off.
  int? get proteinGoal {
    final totals = _part('totals');
    return totals == null ? null : _int(totals['proteinGoal']);
  }

  // Actions -------------------------------------------------------------------

  Map<String, dynamic> _queue(String type, [Map<String, dynamic> extra = const {}]) {
    final at = clock().millisecondsSinceEpoch;
    final op = <String, dynamic>{'id': '$_dev-$at-${_seq++}', 't': type, 'at': at, ...extra};
    _ops.add(op);
    return op;
  }

  void _commit() {
    _save();
    onPublish?.call(pending);
    notifyListeners();
  }

  void addWater(int ml) {
    if (ml <= 0) return;
    final op = _queue('water', {'ml': ml.clamp(1, 5000)});
    _lastAdd = {'of': 'water', 'at': op['at'], 'ml': op['ml']};
    _commit();
  }

  /// Takes water and shake ops stored by the tile. Ids already queued or
  /// acknowledged by the current view are skipped. Undo stays watch-only.
  void adopt(List<Map<String, dynamic>> ops) {
    final known = {
      for (final op in _ops) op['id'],
      for (final id in (_view?['acked'] as List?) ?? const []) '$id',
    };
    var added = false;
    for (final op in ops) {
      final id = op['id'];
      if ((op['t'] != 'water' && op['t'] != 'shake') || id is! String || id.isEmpty || op['at'] is! num) continue;
      if (!known.add(id)) continue;
      _ops.add(Map<String, dynamic>.from(op));
      added = true;
    }
    if (added) _commit();
  }

  void toggleSupp(String id) {
    final current = supps.where((s) => s.id == id).firstOrNull;
    if (current == null) return;
    _queue('supp', {'supp': id, 'day': _today, 'taken': !current.taken});
    _commit();
  }

  void addShake(String foodId) {
    if (!shakes.any((s) => s.id == foodId)) return;
    final op = _queue('shake', {'food': foodId});
    _lastAdd = {'of': 'shake', 'at': op['at'], 'food': foodId};
    _commit();
  }

  void startFast() {
    if (!fastOn || fastStart != null) return;
    _queue('fastStart');
    _commit();
  }

  void endFast() {
    if (!fastOn || fastStart == null) return;
    _queue('fastEnd');
    _commit();
  }

  void logWeight(double kg) {
    if (kg < 20 || kg > 400) return;
    _queue('weight', {'kg': (kg * 1000).round() / 1000});
    _commit();
  }

  bool get canUndo {
    final last = _lastAdd;
    return last != null && last['undone'] != true && _isToday(last['at']);
  }

  bool undoLast() {
    final last = _lastAdd;
    if (last == null || !canUndo) return false;
    _queue('undo', {
      'of': last['of'],
      'addAt': last['at'],
      if (last['of'] == 'water') 'ml': last['ml'],
      if (last['of'] == 'shake') 'food': last['food'],
    });
    _lastAdd = {...last, 'undone': true};
    _commit();
    return true;
  }

  void _save() {
    final view = _view;
    final ops = jsonEncode(_ops);
    final seq = _seq;
    final last = _lastAdd;
    unawaited(() async {
      try {
        final prefs = await SharedPreferences.getInstance();
        if (view != null) await prefs.setString(_viewKey, jsonEncode(view));
        await prefs.setString(_opsKey, ops);
        await prefs.setInt(_seqKey, seq);
        if (last != null) {
          await prefs.setString(_lastKey, jsonEncode(last));
        } else {
          await prefs.remove(_lastKey);
        }
      } catch (e) {
        debugPrint('WatchToday save: $e');
      }
    }());
  }

  @visibleForTesting
  Future<void> reset() async {
    _view = null;
    _ops.clear();
    _seq = 0;
    _dev = 'test';
    _lastAdd = null;
    _loaded = false;
    onPublish = null;
    clock = DateTime.now;
    try {
      final prefs = await SharedPreferences.getInstance();
      for (final k in const [_viewKey, _opsKey, _seqKey, _lastKey, _devKey]) {
        await prefs.remove(k);
      }
    } catch (_) {}
    notifyListeners();
  }
}
