import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gymmane/l10n/l10n.dart';
import 'package:gymmane/models/workout.dart';
import 'package:gymmane/state/fit_state.dart';
import 'package:gymmane/wear/wear_app.dart';

Future<void> _pump(WidgetTester tester) async {
  tester.view.physicalSize = const Size(454, 454);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  fit.resetRoute('home');
  fit.pushRoute('wearProgress');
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

LoggedSession _session(String name, Duration ago) => LoggedSession(
      DateTime.now().subtract(ago),
      1800,
      [
        LoggedExercise('EIeI8Vf', 'Bench Press', 'chest', [LoggedSet(8, 60), LoggedSet(8, 60)]),
      ],
      name: name,
    );

void main() {
  setUp(() {
    fit.saveAndExit();
    fit.sessions.clear();
  });

  tearDown(() {
    fit.resetRoute('home');
    fit.sessions.clear();
  });

  testWidgets('with no workouts it shows full recovery and an empty list', (tester) async {
    await _pump(tester);
    expect(fit.overallRecovery(), 100);
    expect(find.text(t.recoveryOverall(100)), findsOneWidget);
    await _reveal(tester, find.text(t.wearNoWorkouts));
    expect(find.text(t.wearNoWorkouts), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('it shows recovery and the latest workouts, newest first', (tester) async {
    fit.sessions
      ..add(_session('Push day', const Duration(days: 3)))
      ..add(_session('Pull day', const Duration(hours: 2)));
    await _pump(tester);
    expect(find.text(t.recoveryOverall(fit.overallRecovery())), findsOneWidget);

    await _reveal(tester, find.text('Pull day'));
    await _reveal(tester, find.text('Push day'));
    expect(find.text('Pull day'), findsOneWidget);
    expect(find.text('Push day'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
