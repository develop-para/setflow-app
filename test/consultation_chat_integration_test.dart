import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:setflow/app_state.dart';
import 'package:setflow/data/business_repository.dart';
import 'package:setflow/main.dart';
import 'package:setflow/screens/business_screens.dart';
import 'package:setflow/screens/consultation_chat_screen.dart';
import 'package:setflow/screens/coaching_workout_screens.dart';
import 'package:setflow/screens/member_screens.dart';
import 'package:setflow/services/auth_service.dart';
import 'package:setflow/services/push_service.dart';
import 'package:setflow/theme.dart';

const _memberId = 'member-chat';
const _trainerId = 'trainer-chat';
const _consultationId = 'consultation-chat';
const _cancel = ValueKey('consultation-cancel');
const _confirmCancellation = ValueKey('consultation-cancel-confirm');
const _keepConsultation = ValueKey('consultation-cancel-keep');

void main() {
  setUp(() => Auth.use(_ChatAuth()));
  tearDown(() {
    Auth.reset();
    Push.bind(const DisabledPushService());
  });

  testWidgets('member history opens chat and keeps survey withdrawal in info', (
    tester,
  ) async {
    final repository = _ChatRepository();
    final state = AppState(businessRepository: repository);
    addTearDown(state.dispose);
    await state.initialize();
    await _pump(tester, state, const ConsultationHistoryScreen());
    await tester.tap(
      find.byKey(const ValueKey('consultation-history-item-$_consultationId')),
    );
    await tester.pumpAndSettle();

    expect(find.byType(ConsultationChatScreen), findsOneWidget);
    expect(find.text('예전 답변'), findsOneWidget);
    expect(find.byKey(_cancel), findsNothing);
    await tester.tap(find.byTooltip('상담 정보 보기'));
    await tester.pumpAndSettle();
    expect(find.text('상담 상세'), findsOneWidget);
    final revoke = find.byKey(const ValueKey('consultation-profile-revoke'));
    await tester.ensureVisible(revoke);
    await tester.tap(revoke);
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('consultation-profile-revoke-confirm')),
    );
    await tester.pumpAndSettle();

    expect(repository.revokeCalls, 1);
    expect(find.textContaining('공유 철회됨'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('member information hides the previous account after sign-out', (
    tester,
  ) async {
    final repository = _ChatRepository();
    final state = AppState(businessRepository: repository);
    addTearDown(state.dispose);
    await state.initialize();
    await _pump(tester, state, const ConsultationHistoryScreen());
    await tester.tap(
      find.byKey(const ValueKey('consultation-history-item-$_consultationId')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('상담 정보 보기'));
    await tester.pumpAndSettle();
    expect(find.text('나의 신청 내용'), findsOneWidget);

    Auth.reset();
    state.handleExternalAuthSignedOut();
    await tester.pumpAndSettle();

    expect(find.text('나의 신청 내용'), findsNothing);
    expect(
      find.byKey(const ValueKey('coaching-account-expired')),
      findsOneWidget,
    );
    expect(find.byType(CoachingAccountBoundary), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  for (final role in [UserRole.trainer, UserRole.gym]) {
    testWidgets('$role inbox opens chat and keeps consultation information', (
      tester,
    ) async {
      final repository = _ChatRepository(role: role);
      final state = AppState(businessRepository: repository);
      addTearDown(state.dispose);
      await state.initialize();
      state.role = role;
      state.businessWorkspace = await repository.loadWorkspace(role);
      await _pump(tester, state, ConsultationQueuePage(role: role));
      await tester.tap(find.text('채팅 회원'));
      await tester.pumpAndSettle();

      expect(find.byType(ConsultationChatScreen), findsOneWidget);
      expect(
        tester
            .widget<ConsultationChatScreen>(find.byType(ConsultationChatScreen))
            .role,
        role,
      );
      await tester.tap(find.byTooltip('상담 정보 보기'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('trainer-shared-recommendation-profile')),
        findsOneWidget,
      );
      expect(find.text('답변 작성'), findsNothing);
      if (role == UserRole.gym) {
        await tester.tap(find.byKey(const Key('consultation-trainer-select')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('담당 코치').last);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('consultation-assign-trainer')));
        await tester.pumpAndSettle();
        expect(repository.assignCalls, 1);
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    });
  }

  testWidgets('member follow-up restores unanswered inbox and latest preview', (
    tester,
  ) async {
    final repository = _ChatRepository(role: UserRole.trainer)
      ..includeFollowUp = true;
    final state = AppState(businessRepository: repository);
    addTearDown(state.dispose);
    await state.initialize();
    state.businessWorkspace = await repository.loadWorkspace(UserRole.trainer);
    await _pump(
      tester,
      state,
      const ConsultationQueuePage(role: UserRole.trainer),
    );

    expect(find.text('미답변 1'), findsOneWidget);
    expect(find.text('다음은요?'), findsOneWidget);
    expect(find.text('처음 질문'), findsNothing);
    await tester.tap(find.text('미답변 1'));
    await tester.pump();
    expect(find.text('채팅 회원'), findsOneWidget);
    expect(find.text('다음은요?'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 300));
  });

  testWidgets('member active consultation previews the latest follow-up', (
    tester,
  ) async {
    final repository = _ChatRepository()..includeFollowUp = true;
    final state = AppState(businessRepository: repository);
    addTearDown(state.dispose);
    await state.initialize();
    await _pump(tester, state, const CoachingScreen());
    final row = find.byKey(
      const ValueKey('coaching-active-consultation-$_consultationId'),
    );
    expect(
      find.descendant(of: row, matching: find.text('다음은요?')),
      findsOneWidget,
    );
    await tester.ensureVisible(row);
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(find.byType(ConsultationChatScreen), findsOneWidget);
  });

  testWidgets('opening and reselecting coaching refreshes consultations', (
    tester,
  ) async {
    final repository = _ChatRepository()..omitListCache = true;
    final state = AppState(businessRepository: repository);
    addTearDown(state.dispose);
    await state.initialize();
    expect(state.memberConsultations, isEmpty);
    final initialCalls = repository.listCalls;
    repository.omitListCache = false;

    final active = ValueNotifier(true);
    addTearDown(active.dispose);
    await _pump(
      tester,
      state,
      ValueListenableBuilder<bool>(
        valueListenable: active,
        builder: (_, isActive, _) => CoachingScreen(isActive: isActive),
      ),
    );
    final row = find.byKey(
      const ValueKey('coaching-active-consultation-$_consultationId'),
    );
    await tester.scrollUntilVisible(row, 180);
    expect(repository.listCalls, initialCalls + 1);
    expect(
      find.descendant(of: row, matching: find.text('답변 도착')),
      findsOneWidget,
    );

    active.value = false;
    await tester.pump();
    repository.statusOverride = BusinessConsultationStatus.assigned;
    expect(repository.listCalls, initialCalls + 1);
    active.value = true;
    await tester.pumpAndSettle();
    expect(repository.listCalls, initialCalls + 2);
    expect(
      state.memberConsultations.single.status,
      BusinessConsultationStatus.assigned,
    );

    final update = Completer<List<BusinessConsultation>>();
    repository.nextList = update;
    final refresh = find.byKey(const ValueKey('coaching-consultation-refresh'));
    await tester.tap(refresh);
    await tester.pump();
    expect(repository.listCalls, initialCalls + 3);
    expect(tester.widget<IconButton>(refresh).onPressed, isNull);
    active.value = false;
    await tester.pump();
    active.value = true;
    await tester.pump();
    expect(repository.listCalls, initialCalls + 3);

    repository.statusOverride = BusinessConsultationStatus.replied;
    update.complete([repository.consultation]);
    await tester.pumpAndSettle();
    expect(
      state.memberConsultations.single.status,
      BusinessConsultationStatus.replied,
    );
    expect(tester.widget<IconButton>(refresh).onPressed, isNotNull);
  });

  testWidgets(
    'a new reply stays in active consultations and accepts follow-up',
    (tester) async {
      final updates = StreamController<BusinessConsultation>.broadcast();
      addTearDown(updates.close);
      final repository = _ChatRepository()
        ..statusOverride = BusinessConsultationStatus.pending
        ..includeAnswer = false
        ..updates = updates.stream;
      final state = AppState(businessRepository: repository);
      addTearDown(state.dispose);
      await state.initialize();
      await _pump(tester, state, const CoachingScreen());

      final row = find.byKey(
        const ValueKey('coaching-active-consultation-$_consultationId'),
      );
      await tester.scrollUntilVisible(row, 180);
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(find.byType(ConsultationChatScreen), findsOneWidget);
      expect(find.byKey(_cancel), findsOneWidget);

      repository
        ..statusOverride = BusinessConsultationStatus.replied
        ..includeAnswer = true;
      updates.add(repository.consultation);
      await tester.pumpAndSettle();
      expect(find.text('예전 답변'), findsOneWidget);
      expect(find.byKey(_cancel), findsNothing);

      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(row, 180);
      expect(
        find.descendant(of: row, matching: find.text('답변 도착')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: row, matching: find.text('예전 답변')),
        findsOneWidget,
      );
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(find.byType(ConsultationChatScreen), findsOneWidget);
      expect(find.byKey(_cancel), findsNothing);

      const followUp = '다음 운동도 같은 무게로 할까요?';
      await tester.enterText(
        find.byKey(const ValueKey('consultation-chat-draft')),
        followUp,
      );
      await tester.pump();
      final send = find.byKey(const ValueKey('consultation-chat-send'));
      expect(tester.widget<FilledButton>(send).onPressed, isNotNull);
      await tester.tap(send);
      await tester.pumpAndSettle();
      expect(repository.sent.single.consultationId, _consultationId);
      expect(repository.sent.single.text, followUp);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  for (final status in [
    BusinessConsultationStatus.pending,
    BusinessConsultationStatus.assigned,
  ]) {
    testWidgets('member can cancel a consultation in ${status.name} state', (
      tester,
    ) async {
      final updates = StreamController<BusinessConsultation>.broadcast();
      addTearDown(updates.close);
      final repository = _ChatRepository()
        ..statusOverride = status
        ..updates = updates.stream;
      final state = AppState(businessRepository: repository);
      addTearDown(state.dispose);
      await state.initialize();
      await _pump(tester, state, const CoachingScreen());

      final active = find.byKey(
        const ValueKey('coaching-active-consultation-$_consultationId'),
      );
      await tester.ensureVisible(active);
      await tester.tap(active);
      await tester.pumpAndSettle();
      expect(find.byType(ConsultationChatScreen), findsOneWidget);

      await _openCancellation(tester);
      await tester.tap(find.byKey(_keepConsultation));
      await tester.pumpAndSettle();
      expect(repository.cancelledIds, isEmpty);
      expect(state.memberConsultations.single.status, status);

      final staleConsultation = repository.consultation;
      final staleList = Completer<List<BusinessConsultation>>();
      repository.nextList = staleList;
      final refresh = state.refreshMemberConsultations();
      await tester.pump();

      await _openCancellation(tester);
      await tester.tap(find.byKey(_confirmCancellation));
      await tester.pumpAndSettle();
      expect(repository.cancelledIds, [_consultationId]);
      expect(
        state.memberConsultations.single.status,
        BusinessConsultationStatus.cancelled,
      );
      expect(find.byKey(_cancel), findsNothing);
      expect(
        find.byKey(const ValueKey('consultation-chat-draft')),
        findsNothing,
      );
      expect(find.text('예전 답변'), findsOneWidget);

      staleList.complete([staleConsultation]);
      await refresh;
      updates.add(staleConsultation);
      await tester.pumpAndSettle();
      expect(
        state.memberConsultations.single.status,
        BusinessConsultationStatus.cancelled,
      );
      expect(
        find.byKey(const ValueKey('consultation-chat-draft')),
        findsNothing,
      );

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(active, findsNothing);
      expect(find.text('진행 중 상담 0건'), findsOneWidget);
      final history = find.byKey(
        const ValueKey('coaching-consultation-history'),
      );
      await tester.ensureVisible(history);
      await tester.tap(history);
      await tester.pumpAndSettle();
      final historyItem = find.byKey(
        const ValueKey('consultation-history-item-$_consultationId'),
      );
      expect(historyItem, findsOneWidget);
      await tester.tap(historyItem);
      await tester.pumpAndSettle();
      expect(find.byType(ConsultationChatScreen), findsOneWidget);
      expect(
        find.byKey(const ValueKey('consultation-chat-draft')),
        findsNothing,
      );
      expect(find.text('예전 답변'), findsOneWidget);
    });
  }

  testWidgets('a failed consultation cancellation keeps the action available', (
    tester,
  ) async {
    final repository = _ChatRepository()
      ..statusOverride = BusinessConsultationStatus.pending
      ..cancelError = StateError('cancellation unavailable');
    final state = AppState(businessRepository: repository);
    addTearDown(state.dispose);
    await state.initialize();
    await _pump(
      tester,
      state,
      const ConsultationChatScreen(
        consultationId: _consultationId,
        role: UserRole.member,
      ),
    );

    await _openCancellation(tester);
    await tester.tap(find.byKey(_confirmCancellation));
    await tester.pumpAndSettle();
    expect(repository.cancelledIds, [_consultationId]);
    expect(
      state.memberConsultations.single.status,
      BusinessConsultationStatus.pending,
    );
    expect(find.byKey(_cancel), findsOneWidget);
    expect(
      find.byKey(const ValueKey('consultation-cancel-error')),
      findsOneWidget,
    );

    repository.cancelError = null;
    await tester.tap(find.byKey(_confirmCancellation));
    await tester.pumpAndSettle();
    expect(repository.cancelledIds, [_consultationId, _consultationId]);
    expect(
      state.memberConsultations.single.status,
      BusinessConsultationStatus.cancelled,
    );
  });

  for (final event in [
    'consultation_reply',
    'consultation_message',
    'consultation_assigned',
  ]) {
    testWidgets('$event opens uncached conversation by ID only once', (
      tester,
    ) async {
      final repository = _ChatRepository()..omitListCache = true;
      final notification = PushOpen(
        kind: 'coaching_feedback',
        data: {'event': event, 'consultationId': _consultationId},
      );
      final push = _ChatPush(notification);
      Push.bind(push);
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await push.events.close();
      });
      await tester.pumpWidget(SetflowApp(businessRepository: repository));
      await tester.pump(const Duration(milliseconds: 1900));
      await tester.pumpAndSettle();

      final opened = find.byType(ConsultationChatScreen);
      expect(opened, findsOneWidget);
      expect(
        tester.widget<ConsultationChatScreen>(opened).consultationId,
        _consultationId,
      );
      expect(repository.loadCalls, 1);
      expect(find.text('처음 질문'), findsOneWidget);
      push.events.add(notification);
      await tester.pumpAndSettle();
      expect(
        find.byType(ConsultationChatScreen, skipOffstage: false),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  }
}

Future<void> _openCancellation(WidgetTester tester) async {
  final action = find.byKey(_cancel);
  await tester.ensureVisible(action);
  await tester.tap(action);
  await tester.pumpAndSettle();
  expect(find.byKey(_confirmCancellation), findsOneWidget);
  expect(find.byKey(_keepConsultation), findsOneWidget);
}

Future<void> _pump(WidgetTester tester, AppState state, Widget screen) async {
  await tester.binding.setSurfaceSize(const Size(480, 1100));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    AppScope(
      notifier: state,
      child: MaterialApp(theme: SetflowTheme.light, home: screen),
    ),
  );
  await tester.pumpAndSettle();
}

class _ChatRepository extends Fake
    implements
        BusinessRepository,
        ConsultationChatRepository,
        ConsultationRecommendationProfileShareRepository {
  _ChatRepository({this.role = UserRole.member});

  final UserRole role;
  bool includeAnswer = true;
  bool includeFollowUp = false;
  bool omitListCache = false;
  bool revoked = false;
  int revokeCalls = 0;
  int assignCalls = 0;
  int loadCalls = 0;
  int listCalls = 0;
  String? assignedTrainerId;
  BusinessConsultationStatus? statusOverride;
  Completer<List<BusinessConsultation>>? nextList;
  Stream<BusinessConsultation>? updates;
  final cancelledIds = <String>[];
  final sent = <SendConsultationMessageInput>[];
  Object? cancelError;

  BusinessConsultation get consultation => BusinessConsultation(
    id: _consultationId,
    userId: _memberId,
    trainerId: _trainerId,
    assignedTrainerId: assignedTrainerId,
    gymId: 'gym-chat',
    status:
        statusOverride ??
        (includeFollowUp && role == UserRole.member
            ? BusinessConsultationStatus.pending
            : BusinessConsultationStatus.replied),
    isRead: true,
    memberName: '채팅 회원',
    trainerName: '담당 코치',
    gymName: '채팅 센터',
    goal: '근력 향상',
    level: '초급',
    question: '처음 질문',
    createdAt: DateTime.utc(2026, 9, 25),
    sharedRecommendationProfile: RecommendationProfile(
      experienceLevel: TrainingExperienceLevel.beginner,
      availableEquipment: const {TrainingEquipment.bodyweight},
      painRegions: const {},
      painLevel: 0,
      restrictedMovements: const {},
      injuryNote: '',
      recoveryStatus: TrainingRecoveryStatus.normal,
      recoveryRecordedAt: DateTime.utc(2026, 9, 25),
      updatedAt: DateTime.utc(2026, 9, 25),
    ),
    recommendationProfileShareRevokedAt: revoked ? DateTime.now() : null,
    messages: [
      if (includeAnswer)
        BusinessConsultationMessage(
          id: 'initial-answer',
          consultationId: _consultationId,
          sender: BusinessMessageSender.trainer,
          senderId: 'trainer-user',
          text: '예전 답변',
          createdAt: DateTime.utc(2026, 9, 26),
        ),
      if (includeFollowUp)
        BusinessConsultationMessage(
          id: 'follow-up',
          consultationId: _consultationId,
          sender: BusinessMessageSender.member,
          senderId: _memberId,
          text: '다음은요?',
          createdAt: DateTime.utc(2026, 9, 27),
        ),
    ],
  );

  BusinessAccess get access => BusinessAccess(
    userId: _memberId,
    accountRole: role,
    resolvedRole: role,
    availableRoles: {role},
  );

  @override
  Future<BusinessAccess> loadAccess() async => access;

  @override
  Future<BusinessWorkspaceData> loadWorkspace(UserRole requestedRole) async =>
      BusinessWorkspaceData(
        role: requestedRole,
        access: access,
        profile: requestedRole == UserRole.gym
            ? const GymBusinessProfile(
                id: 'gym-chat',
                ownerUserId: _memberId,
                name: '채팅 센터',
                status: BusinessProfileStatus.verified,
              )
            : null,
        dashboardStats: const BusinessDashboardMetrics(),
        consultations: [consultation],
        trainers: const [
          GymTrainerRecord(
            id: 'gym-trainer-chat',
            gymId: 'gym-chat',
            trainerId: _trainerId,
            displayName: '담당 코치',
            status: 'active',
            memberCount: 1,
            averageRating: 5,
            monthlySales: 0,
          ),
        ],
      );

  @override
  Future<List<PublicTrainer>> listPublicTrainers() async => const [];

  @override
  Future<List<BusinessConsultation>> listMyConsultations() async {
    listCalls++;
    final queued = nextList;
    nextList = null;
    if (queued != null) return queued.future;
    return omitListCache ? [] : [consultation];
  }

  @override
  Future<void> cancelMyConsultation(String consultationId) async {
    cancelledIds.add(consultationId);
    if (cancelError case final Object error) throw error;
    statusOverride = BusinessConsultationStatus.cancelled;
  }

  @override
  Future<MemberSharingPreferences> loadMySharingPreferences() async =>
      const MemberSharingPreferences(
        shareBodyData: false,
        shareWorkoutRecords: false,
        marketing: false,
      );

  @override
  Future<List<BusinessCoachingSchedule>> listCoachingSchedules({
    DateTime? from,
    DateTime? to,
  }) async => const [];

  @override
  Future<List<RoutineShareRecord>> listIncomingRoutineShares() async =>
      const [];

  @override
  Future<List<RoutineShareRecord>> listOutgoingRoutineShares({
    String? routineId,
  }) async => const [];

  @override
  Future<List<PersonalRoutineRecord>> listPersonalRoutines() async => const [];

  @override
  Future<List<BusinessInviteRecord>> listBusinessInvites(
    String gymId, {
    BusinessInviteStatus? status,
  }) async => const [];

  @override
  Future<BusinessConsultation> loadConsultation(String id) async {
    loadCalls++;
    return consultation;
  }

  @override
  Stream<BusinessConsultation> watchConsultation(String id) =>
      updates ?? const Stream.empty();

  @override
  Future<BusinessConsultation> sendConsultationMessage(
    SendConsultationMessageInput input,
  ) async {
    sent.add(input);
    return consultation;
  }

  @override
  Future<void> revokeRecommendationProfileShare(String id) async {
    revokeCalls++;
    revoked = true;
  }

  @override
  Future<BusinessConsultation> assignConsultation(
    AssignConsultationInput input,
  ) async {
    assignCalls++;
    assignedTrainerId = input.trainerId;
    return consultation;
  }
}

class _ChatAuth extends Fake implements AuthService {
  @override
  AuthUser get currentUser =>
      const AuthUser(id: _memberId, displayName: '채팅 회원');

  @override
  bool get hasAuthenticatedUser => true;

  @override
  String get currentDisplayName => '채팅 회원';

  @override
  Stream<AuthChange> get authChanges => const Stream.empty();

  @override
  Future<bool> isVerifiedAdmin() async => false;
}

class _ChatPush extends DisabledPushService {
  _ChatPush(this.notification);

  final PushOpen notification;
  final events = StreamController<PushOpen>.broadcast();

  @override
  Stream<PushOpen> get opens => events.stream;

  @override
  Future<PushOpen?> initialOpen() async => notification;
}
