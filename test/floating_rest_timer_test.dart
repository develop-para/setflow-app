import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:setflow/app_state.dart';
import 'package:setflow/data/app_repository.dart';
import 'package:setflow/main.dart';
import 'package:setflow/screens/member_screens.dart';
import 'package:setflow/screens/workout_screens.dart';

void main() {
  final date = DateTime(2026, 7, 23);

  Future<AppState> mount(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final repository = MemoryAppRepository(
      initialSnapshot: const AppSnapshot(
        role: UserRole.member,
        isDarkMode: false,
        weightUnit: 'kg',
        restDefaultSeconds: 90,
        autoRecommendNextExercise: false,
        sessions: {},
        routines: [],
      ),
    );
    await tester.pumpWidget(SetflowApp(repository: repository));
    await tester.pump(const Duration(milliseconds: 1900));
    await tester.pumpAndSettle();
    return AppScope.of(tester.element(find.byType(HomeScreen)));
  }

  Future<void> open(WidgetTester tester, Widget screen) async {
    Navigator.of(
      tester.element(find.byType(HomeScreen)),
    ).push<void>(MaterialPageRoute(builder: (_) => screen));
    await tester.pumpAndSettle();
  }

  testWidgets('exercise selection remains tappable during an active rest', (
    tester,
  ) async {
    final state = await mount(tester);
    await open(tester, DailyWorkoutScreen(date: date));
    state.startRestTimer(90);
    await tester.pump();

    expect(find.text('휴식 중'), findsNothing);
    await tester.tap(find.text('운동 선택'));
    await tester.pumpAndSettle();
    expect(find.byType(ExerciseLibraryScreen), findsOneWidget);
    expect(state.restRemaining, greaterThan(0));

    state.cancelRestTimer();
  });

  testWidgets('a new or extended rest does not open a window in the app', (
    tester,
  ) async {
    final state = await mount(tester);
    state.startRestTimer(90);
    await tester.pump();
    final firstSession = state.restSessionId;
    expect(find.text('휴식 중'), findsNothing);

    state.extendRestTimer();
    await tester.pump();
    expect(state.restSessionId, firstSession);
    expect(state.restRemaining, greaterThan(90));
    expect(find.text('+30초'), findsNothing);

    state.startRestTimer(60);
    await tester.pump();
    expect(state.restSessionId, firstSession + 1);
    expect(state.restRemaining, greaterThan(0));
    expect(find.text('휴식 중'), findsNothing);

    state.cancelRestTimer();
  });

  testWidgets('the exercise search accepts input with the keyboard and timer', (
    tester,
  ) async {
    final state = await mount(tester);
    await open(tester, ExerciseLibraryScreen(date: date));
    state.startRestTimer(90);
    await tester.pump();

    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetDevicePixelRatio);
    tester.view.viewInsets = const FakeViewPadding(bottom: 280);
    addTearDown(tester.view.resetViewInsets);
    await tester.pump();
    await tester.enterText(find.byType(TextFormField), '바벨 벤치 프레스');
    await tester.pumpAndSettle();

    expect(find.widgetWithText(ListTile, '바벨 벤치 프레스'), findsOneWidget);
    expect(find.text('휴식 중'), findsNothing);
    expect(state.restRemaining, greaterThan(0));
    expect(tester.takeException(), isNull);

    state.cancelRestTimer();
  });
}
