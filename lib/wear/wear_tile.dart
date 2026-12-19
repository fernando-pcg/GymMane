import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../l10n/l10n.dart';
import '../models/day_clock.dart';
import '../services/watch_today.dart';
import '../widgets/nutrition_art.dart';

/// The water and protein tile (see WATCH_TILE.md): pushes today's numbers and
/// the vessel frames to the native tile, and adopts the taps it stored.
class NutriTile with WidgetsBindingObserver {
  NutriTile._();

  static final NutriTile _i = NutriTile._();

  static const _channel = MethodChannel('gymmane/wear');
  static const _levels = 20;
  static const _height = 112;
  static const _waterKeyPref = 'gm_tile_frames_water';
  static const _proteinKeyPref = 'gm_tile_frames_protein';

  bool _started = false;
  bool _rendering = false;
  bool _renderAgain = false;
  bool _framesOn = false;
  String _last = '';
  Map<String, Object?>? _frames;

  static Future<void> init() async {
    if (_i._started) return;
    _i._started = true;
    try {
      WatchToday.instance.addListener(_i._onToday);
      _channel.setMethodCallHandler((call) async {
        if (call.method == 'tilePending') await _i._adopt();
        return null;
      });
      WidgetsBinding.instance.addObserver(_i);
      await _i._adopt();
      _i._push();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _i._framesOn = true;
        unawaited(_i._render());
      });
    } catch (e) {
      debugPrint('NutriTile init: $e');
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_adopt());
  }

  void _onToday() {
    _push();
    if (_framesOn && _desiredKey(_proteinLook()) != _renderedProtein) unawaited(_render());
  }

  Future<void> _adopt() async {
    try {
      final raw = await _channel.invokeMethod<List<Object?>>('takeTile');
      if (raw == null || raw.isEmpty) return;
      WatchToday.instance.adopt([
        for (final e in raw)
          if (e is Map) Map<String, dynamic>.from(e),
      ]);
    } catch (e) {
      debugPrint('NutriTile takeTile: $e');
    }
  }

  void _push() {
    try {
      final map = payload(WatchToday.instance, dec: decimalSeparator, cutoff: dayCutoffHour, frames: _frames);
      final json = jsonEncode(map);
      if (json == _last) return;
      _last = json;
      _channel.invokeMethod<void>('nutri', map).catchError((Object e) {
        debugPrint('NutriTile push: $e');
      });
    } catch (e) {
      debugPrint('NutriTile push: $e');
    }
  }

  @visibleForTesting
  static Map<String, Object?> payload(
    WatchToday w, {
    required String dec,
    required int cutoff,
    Map<String, Object?>? frames,
    DateTime? now,
  }) {
    final water = w.waterOn
        ? <String, Object?>{
            'ml': w.waterMl,
            'goal': w.waterGoalMl,
            'step': w.glassMl,
            'mode': w.imperial ? 'oz' : 'L',
          }
        : null;
    final totals = w.totals;
    final shakes = w.shakes;
    final shake = shakes.isEmpty
        ? null
        : <String, Object?>{'id': shakes.first.id, 'name': shakes.first.name, 'g': shakes.first.protein.round()};
    final goal = w.proteinGoal;
    final protein = totals != null
        ? <String, Object?>{'g': totals.protein, 'goal': totals.proteinGoal, 'shake': shake}
        : goal == null
            ? null
            : <String, Object?>{'g': 0, 'goal': goal, 'shake': shake};
    return {
      'on': w.hasView && (water != null || protein != null),
      'day': WatchToday.dayKey(now ?? DateTime.now()),
      'cutoff': cutoff,
      'dec': dec,
      'water': water,
      'protein': protein,
      'frames': frames,
    };
  }

  // Frames ---------------------------------------------------------------------

  String _renderedProtein = '';

  VesselLook _proteinLook() {
    final shakes = WatchToday.instance.shakes;
    final first = shakes.isEmpty ? null : shakes.first;
    return VesselLook.shake(shakeTone(first?.name ?? '', first?.id ?? ''));
  }

  static String _desiredKey(VesselLook look) => '${look.asset}|${look.liquid.toARGB32()}|$_levels|$_height|1';

  Future<void> _render() async {
    if (_rendering) {
      _renderAgain = true;
      return;
    }
    _rendering = true;
    try {
      do {
        _renderAgain = false;
        final dir = Directory('${(await getApplicationSupportDirectory()).path}/tile_frames');
        final prefs = await SharedPreferences.getInstance();
        final water = await _frameSet(dir, prefs, 'water', _waterKeyPref, VesselLook.water);
        final protein = await _frameSet(dir, prefs, 'protein', _proteinKeyPref, _proteinLook());
        if (water == null || protein == null) continue;
        _renderedProtein = protein;
        _frames = {
          'water': '${dir.path}/water_',
          'protein': '${dir.path}/protein_',
          'n': _levels,
          'key': '$water#$protein',
        };
        _push();
        if (_desiredKey(_proteinLook()) != _renderedProtein) _renderAgain = true;
      } while (_renderAgain);
    } catch (e) {
      debugPrint('NutriTile render: $e');
    } finally {
      _rendering = false;
    }
  }

  /// Renders one vessel's frames unless they are cached; returns its key.
  Future<String?> _frameSet(Directory dir, SharedPreferences prefs, String name, String pref, VesselLook look) async {
    final key = _desiredKey(look);
    final last = File('${dir.path}/${name}_$_levels.png');
    if (prefs.getString(pref) == key && last.existsSync()) return key;
    dir.createSync(recursive: true);
    final image = await _load(look.asset);
    final mask = await _load(look.asset.replaceFirst('.webp', '-mask.webp'));
    final texture = look.texture == null ? null : await _load(look.texture!);
    try {
      final size = Size(_height * image.width / image.height, _height.toDouble());
      for (var i = 0; i <= _levels; i++) {
        final picture = paintVesselFrame(
          look: look,
          image: image,
          mask: mask,
          texture: texture,
          level: i / _levels,
          phase: (i * 0.071) % 1,
          size: size,
        );
        final frame = await picture.toImage(size.width.ceil(), size.height.ceil());
        picture.dispose();
        final png = await frame.toByteData(format: ui.ImageByteFormat.png);
        frame.dispose();
        if (png != null) {
          await File('${dir.path}/${name}_$i.png').writeAsBytes(png.buffer.asUint8List(), flush: true);
        }
        await Future<void>.delayed(Duration.zero);
      }
    } finally {
      image.dispose();
      mask.dispose();
      texture?.dispose();
    }
    await prefs.setString(pref, key);
    return key;
  }

  static Future<ui.Image> _load(String asset) async {
    final data = await rootBundle.load(asset);
    final codec = await ui.instantiateImageCodec(data.buffer.asUint8List());
    final frame = await codec.getNextFrame();
    codec.dispose();
    return frame.image;
  }
}
