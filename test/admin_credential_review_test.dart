import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:setflow/app_state.dart';
import 'package:setflow/data/business_repository.dart';
import 'package:setflow/screens/business_screens.dart';
import 'package:setflow/theme.dart';

void main() {
  for (final entry in <TrainerCredentialStatus, String>{
    TrainerCredentialStatus.matched: '공단 조회 · 자격 일치',
    TrainerCredentialStatus.notFound: '공단 조회 · 일치 자료 없음',
    TrainerCredentialStatus.administrativeAction: '공단 조회 · 행정처분 확인 필요',
    TrainerCredentialStatus.unavailable: '공단 조회 · 확인 보류',
  }.entries) {
    testWidgets(
      'admin sees ${entry.key.name} evidence before manual approval',
      (tester) async {
        final state = _ReviewState([
          _application(
            TrainerCredentialVerification(
              id: 'check-1',
              status: entry.key,
              message: '공단이 반환한 확인 안내',
              details: const ['종목 · 보디빌딩', '취득일 · 2024-08-20'],
              checkedAt: DateTime(2026, 10, 27, 14, 5),
            ),
          ),
        ]);
        await _pumpReview(tester, state);

        expect(find.text(entry.value), findsOneWidget);
        expect(find.text('공단이 반환한 확인 안내'), findsOneWidget);
        expect(find.text('종목 · 보디빌딩'), findsOneWidget);
        expect(find.textContaining('조회 시각 · 2026.10.27 14:05'), findsOneWidget);
        expect(find.textContaining('자격번호 00123456'), findsOneWidget);
        expect(state.decisions, isEmpty);

        await tester.ensureVisible(find.text('승인'));
        await tester.tap(find.text('승인'));
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.textContaining(entry.value),
          ),
          findsOneWidget,
        );
        expect(state.decisions, isEmpty);
        await tester.tap(find.text('승인 및 배지 발급'));
        await tester.pumpAndSettle();
        expect(state.decisions, ['approved']);
      },
    );
  }

  testWidgets('missing lookup stays visible as a manual review', (
    tester,
  ) async {
    final state = _ReviewState([_application(null)]);
    await _pumpReview(tester, state);

    expect(find.text('공단 조회 기록 없음 · 서류 확인 필요'), findsOneWidget);
    expect(find.text('공단 조회 · 자격 일치'), findsNothing);
    expect(state.decisions, isEmpty);
  });

  testWidgets('admin opens the actual signed certificate photo', (
    tester,
  ) async {
    final state = _ReviewState([
      _application(
        null,
        documents: const [
          BusinessApplicationDocument(
            id: 'document-1',
            type: TrainerApplicationDocumentType.nationalCertificate,
            imageUrl:
                'https://storage.example.test/private/certificate.jpg?token=signed',
          ),
        ],
      ),
    ]);
    await _pumpReview(tester, state);

    await tester.tap(find.text('자격증 사진 보기'));
    await tester.pumpAndSettle();

    expect(find.widgetWithText(AppBar, '자격증 사진 보기'), findsOneWidget);
    final image = tester.widget<Image>(find.byType(Image));
    expect(
      (image.image as NetworkImage).url,
      'https://storage.example.test/private/certificate.jpg?token=signed',
    );
    expect(find.byType(InteractiveViewer), findsOneWidget);
    expect(state.decisions, isEmpty);
  });

  testWidgets('large text can read lookup and reach the approval action', (
    tester,
  ) async {
    final state = _ReviewState([
      _application(
        const TrainerCredentialVerification(
          id: 'check-1',
          status: TrainerCredentialStatus.administrativeAction,
          message: '행정처분 내용과 제출된 사진을 확인해주세요.',
          details: ['행정처분 · 자격정지'],
        ),
      ),
    ]);
    await _pumpReview(tester, state, textScale: 2);
    await tester.ensureVisible(find.text('승인'));
    await tester.tap(find.text('승인'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('승인 및 배지 발급'), findsOneWidget);
    expect(state.decisions, isEmpty);
  });

  testWidgets('unavailable signed photo keeps review evidence visible', (
    tester,
  ) async {
    final state = _ReviewState([
      _application(
        null,
        documents: const [
          BusinessApplicationDocument(
            id: 'unavailable-photo',
            type: TrainerApplicationDocumentType.nationalCertificate,
            imageUrl: null,
          ),
        ],
      ),
    ]);
    await _pumpReview(tester, state);

    expect(find.textContaining('사진을 불러오지 못했어요. 새로고침 후'), findsOneWidget);
    expect(find.text('공단 조회 기록 없음 · 서류 확인 필요'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('application-document-unavailable-photo')),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });
}

BusinessApplication _application(
  TrainerCredentialVerification? verification, {
  List<BusinessApplicationDocument> documents = const [],
}) => BusinessApplication(
  id: 'application-1',
  kind: BusinessApplicationKind.trainer,
  status: BusinessApplicationStatus.pending,
  applicantName: '실트레이너',
  qualification: TrainerQualification.lifestyle2,
  credentialNumber: '00123456',
  credentialVerification: verification,
  documents: documents,
);

Future<void> _pumpReview(
  WidgetTester tester,
  _ReviewState state, {
  double textScale = 1,
}) async {
  await tester.binding.setSurfaceSize(const Size(432, 1000));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  addTearDown(state.dispose);
  await tester.pumpWidget(
    AppScope(
      notifier: state,
      child: MaterialApp(
        theme: SetflowTheme.light,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: const AdminReviewPage(),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

class _ReviewState extends AppState {
  _ReviewState(this.applications);

  final List<BusinessApplication> applications;
  final List<String> decisions = [];

  @override
  bool get usesLiveBusinessData => true;

  @override
  List<BusinessApplication> get businessApplications => applications;

  @override
  Future<void> completeAdminReview({
    required String reviewId,
    required String applicantName,
    required String status,
    String reason = '',
  }) async {
    decisions.add(status);
  }
}
