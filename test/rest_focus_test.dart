import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:setflow/app_state.dart';
import 'package:setflow/screens/workout_screens.dart';
import 'package:setflow/theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final date = DateTime(2026, 11, 6);
  const channel = MethodChannel('com.teampara.setflow/rest_timer');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <MethodCall>[];

  setUp(() {
    calls.clear();
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  Future<AppState> pumpDay(
    WidgetTester tester, {
    Size size = const Size(432, 900),
    double scale = 1,
  }) async {
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final state = AppState();
    await state.initialize();
    addTearDown(state.dispose);
    state.addExercise(date, state.exercises.first);
    state.addExercise(date, state.exercises[1]);
    final session = state.sessions[state.dateOnly(date)]!;
    while (session.exercises.first.sets.length < 2) {
      state.addSet(session.exercises.first);
    }
    await tester.pumpWidget(
      AppScope(
        notifier: state,
        child: MaterialApp(
          theme: SetflowTheme.light,
          builder: (context, child) => MediaQuery.withClampedTextScaling(
            minScaleFactor: scale,
            maxScaleFactor: scale,
            child: child!,
          ),
          home: DailyWorkoutScreen(date: date),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return state;
  }

  WorkoutSession sessionOf(AppState state) =>
      state.sessions[state.dateOnly(date)]!;

  test('rest focus says how many sets are left', () async {
    final state = AppState();
    await state.initialize();
    addTearDown(state.dispose);
    state.addExercise(date, state.exercises.first);
    final session = state.sessions[state.dateOnly(date)]!;
    final exercise = session.exercises.single;
    state.addSet(exercise);

    final total = exercise.sets.length;
    exercise.sets.first.completed = true;
    final focus = AppState.restFocusFor(session, exercise);
    expect(focus.setsLeft, total - 1);
    expect(focus.exerciseName, exercise.template.name);
    expect(focus.nextExercise, isNull);
  });

  test('once an exercise is done the focus names what comes next', () async {
    final state = AppState();
    await state.initialize();
    addTearDown(state.dispose);
    state.addExercise(date, state.exercises.first);
    state.addExercise(date, state.exercises[1]);
    final session = state.sessions[state.dateOnly(date)]!;
    final first = session.exercises.first;

    for (final set in first.sets) {
      set.completed = true;
    }
    final focus = AppState.restFocusFor(session, first);

    expect(focus.setsLeft, 0);
    expect(
      focus.nextExercise,
      session.exercises[1].template.name,
      reason: '다음 종목을 못 찾았다',
    );
  });

  test('the last exercise has nothing after it', () async {
    final state = AppState();
    await state.initialize();
    addTearDown(state.dispose);
    state.addExercise(date, state.exercises.first);
    final session = state.sessions[state.dateOnly(date)]!;
    final only = session.exercises.single;
    for (final set in only.sets) {
      set.completed = true;
    }
    final focus = AppState.restFocusFor(session, only);

    expect(focus.setsLeft, 0);
    expect(focus.nextExercise, isNull);
  });

  test('completing a set fills the focus before the timer starts', () async {
    // The notification's second line rides on the start intent, so the focus
    // has to be there when the timer is started — not stamped on afterwards.
    final state = AppState();
    await state.initialize();
    addTearDown(state.dispose);
    state.addExercise(date, state.exercises.first);
    final session = state.sessions[state.dateOnly(date)]!;
    final exercise = session.exercises.single;
    state.addSet(exercise);

    await state.toggleSet(exercise.sets.first);

    expect(state.restRemaining, greaterThan(0));
    expect(state.restFocus, isNotNull);
    expect(state.restFocus!.exerciseName, exercise.template.name);
    expect(
      state.restFocus!.setsLeft,
      exercise.sets.where((s) => !s.completed).length,
    );
    expect(state.restTimerDetail, contains(exercise.template.name));
    final start = calls.where((call) => call.method == 'start').single;
    expect(start.arguments['detail'], state.restTimerDetail);

    state.cancelRestTimer();
  });

  test('a rest that is not about a set carries no stale story', () async {
    // A shared rest from a together room replaces the previous set's context.
    final state = AppState();
    await state.initialize();
    addTearDown(state.dispose);
    state.addExercise(date, state.exercises.first);
    final session = state.sessions[state.dateOnly(date)]!;
    final exercise = session.exercises.single;
    await state.toggleSet(exercise.sets.first);
    expect(state.restFocus, isNotNull);

    state.startRestTimer(60);

    expect(state.restFocus, isNull, reason: '지난 세트 얘기가 공유 휴식에 남았다');
    expect(state.restTimerDetail, isNull);

    state.cancelRestTimer();
  });

  testWidgets('logging a set starts a rest that knows where you are', (
    tester,
  ) async {
    final state = await pumpDay(tester);

    // 종목이 둘이라 1세트 키가 두 번 나온다 — 키가 세트 번호만 담아서 그렇다.
    // 첫 종목의 것이 앞에 온다.
    await tester.drag(
      find.byKey(const ValueKey('inline-set-weight-1')).first,
      const Offset(400, 0),
    );
    await tester.pumpAndSettle();

    expect(state.restRemaining, greaterThan(0));
    expect(state.restFocus, isNotNull);
    expect(
      state.restFocus!.setsLeft,
      sessionOf(state).exercises.first.sets.where((s) => !s.completed).length,
    );

    state.cancelRestTimer();
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
  });

  test('extending a rest preserves its native detail', () async {
    final state = AppState();
    await state.initialize();
    addTearDown(state.dispose);
    state.startRestTimer(
      90,
      focus: const RestFocus(exerciseName: '랫풀다운', setsLeft: 2),
    );

    await Future<void>.value();
    final first = calls.where((call) => call.method == 'start').single;
    expect(first.arguments['detail'], '랫풀다운 · 남은 세트 2');
    state.extendRestTimer();
    await Future<void>.value();
    final starts = calls.where((call) => call.method == 'start');
    expect(starts, hasLength(2));
    final extended = starts.last;
    expect(extended.arguments['detail'], first.arguments['detail']);
    expect(
      extended.arguments['endsAtMillis'],
      (first.arguments['endsAtMillis'] as int) + 30000,
    );

    state.cancelRestTimer();
  });

  test(
    'a shared rest sends only the duration without exercise detail',
    () async {
      final state = AppState();
      await state.initialize();
      addTearDown(state.dispose);
      state.startRestTimer(45);

      await Future<void>.value();
      final start = calls.where((call) => call.method == 'start').single;
      expect(start.arguments['seconds'], 45);
      expect(start.arguments.containsKey('detail'), isFalse);

      state.cancelRestTimer();
    },
  );

  test(
    'cancelling a rest clears the next exercise and the native timer',
    () async {
      final state = AppState();
      await state.initialize();
      addTearDown(state.dispose);
      state.startRestTimer(
        90,
        focus: const RestFocus(
          exerciseName: '랫풀다운',
          setsLeft: 0,
          nextExercise: '스쿼트',
        ),
      );

      await Future<void>.value();
      final start = calls.where((call) => call.method == 'start').single;
      expect(start.arguments['detail'], '다음: 스쿼트');
      state.cancelRestTimer();
      await Future<void>.value();
      expect(state.restRemaining, 0);
      expect(state.restFocus, isNull);
      expect(state.restTimerDetail, isNull);
      expect(calls.where((call) => call.method == 'cancel'), hasLength(1));
    },
  );

  testWidgets('large text stays usable while the native timer runs', (
    tester,
  ) async {
    final state = await pumpDay(tester, size: const Size(393, 852), scale: 2);
    state.startRestTimer(
      90,
      focus: const RestFocus(exerciseName: '인클라인 덤벨 프레스', setsLeft: 3),
    );
    await tester.pump();

    expect(find.text('휴식 중'), findsNothing);
    await tester.tap(find.byTooltip('기록 메뉴'));
    await tester.pumpAndSettle();
    expect(find.text('휴식 타이머 설정'), findsOneWidget);
    expect(tester.takeException(), isNull);
    expect(state.restRemaining, greaterThan(0));

    state.cancelRestTimer();
    await tester.pumpAndSettle();
  });
}
