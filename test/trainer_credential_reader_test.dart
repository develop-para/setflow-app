import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:setflow/data/trainer_credential.dart';
import 'package:setflow/services/trainer_credential_reader.dart';
import 'package:setflow/services/trainer_document_picker.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('certificate OCR draft', () {
    test('reads labeled fields, spaced Korean and leading zeroes', () {
      final draft = TrainerCredentialDraft.fromRecognizedText('''
제 00123456 호
2급 생활 스포츠 지도사
성 명 : 홍 길 동
생년월일 : 1991년 1월 1일
''');
      expect(draft.holderName, '홍길동');
      expect(draft.credentialNumber, '00123456');
      expect(draft.qualification, TrainerQualification.lifestyle2);
    });

    test('accepts labels and values on adjacent lines', () {
      final draft = TrainerCredentialDraft.fromRecognizedText('''
자 격 증 발 급 번 호
제 00004567 호
성명
김민지
건강운동관리사
''');
      expect(draft.holderName, '김민지');
      expect(draft.credentialNumber, '00004567');
      expect(draft.qualification, TrainerQualification.healthExerciseManager);
    });

    test('recognizes qualification grade in parentheses', () {
      final draft = TrainerCredentialDraft.fromRecognizedText(
        '전문스포츠지도사 (1급)\n발급번호：00012345\n이름：이하늘',
      );
      expect(draft.qualification, TrainerQualification.professional1);
      expect(draft.credentialNumber, '00012345');
      expect(draft.holderName, '이하늘');
    });

    test('recognizes each supported qualification', () {
      for (final qualification in TrainerQualification.values) {
        final draft = TrainerCredentialDraft.fromRecognizedText(
          qualification.label,
        );
        expect(draft.qualification, qualification);
      }
    });

    test('does not guess names from signatures or numbers from dates', () {
      final draft = TrainerCredentialDraft.fromRecognizedText('''
홍길동
19901212
20260101
문화체육관광부 장관 김영수
생활스포츠지도사
''');
      expect(draft.isEmpty, isTrue);
    });

    test(
      'leaves conflicting names, numbers and qualifications for correction',
      () {
        final draft = TrainerCredentialDraft.fromRecognizedText('''
성명: 홍길동
이름: 김민지
자격증 번호: 00123456
제 00876543 호
1급 생활스포츠지도사
2급 생활스포츠지도사
''');
        expect(draft.isEmpty, isTrue);
      },
    );

    test('repeated identical fields are not ambiguous', () {
      final draft = TrainerCredentialDraft.fromRecognizedText('''
성명: 홍길동
성 명: 홍 길 동
자격번호: 00123456
제 00123456 호
2급 생활스포츠지도사
2급 생활스포츠지도사
''');
      expect(draft.holderName, '홍길동');
      expect(draft.credentialNumber, '00123456');
      expect(draft.qualification, TrainerQualification.lifestyle2);
    });

    test('does not repair uncertain OCR digits or accept long numbers', () {
      for (final value in ['OO123456', '00123I56', '123456789', '123-45678']) {
        final draft = TrainerCredentialDraft.fromRecognizedText('자격번호: $value');
        expect(draft.credentialNumber, isNull, reason: value);
      }
    });

    test('does not treat another form label or a phrase as a name', () {
      for (final text in ['성명\n생년월일', '성명\n자격증', '성명: 홍길동 생년월일']) {
        expect(
          TrainerCredentialDraft.fromRecognizedText(text).holderName,
          isNull,
        );
      }
    });

    test(
      'invalid double-digit grade is not silently changed to a supported one',
      () {
        expect(
          TrainerCredentialDraft.fromRecognizedText(
            '12급 생활스포츠지도사',
          ).qualification,
          isNull,
        );
      },
    );
  });

  group('on-device OCR channel', () {
    final document = PickedTrainerDocument(
      bytes: Uint8List.fromList([1, 2, 3]),
      fileName: 'certificate.jpg',
      contentType: 'image/jpeg',
    );
    const reader = PluginTrainerCredentialReader();

    setUp(() {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
    });
    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            PluginTrainerCredentialReader.channel,
            null,
          );
      debugDefaultTargetPlatformOverride = null;
    });

    test('sends selected image bytes and parses the native result', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(PluginTrainerCredentialReader.channel, (
            call,
          ) async {
            expect(call.method, 'recognize');
            expect(call.arguments, {'bytes': document.bytes});
            return '성명: 홍길동\n제 00123456 호\n건강운동관리사';
          });
      final draft = await reader.read(document);
      expect(draft.holderName, '홍길동');
      expect(draft.credentialNumber, '00123456');
      expect(draft.qualification, TrainerQualification.healthExerciseManager);
    });

    test('native failure gives a manual-entry message', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(PluginTrainerCredentialReader.channel, (
            _,
          ) async {
            throw PlatformException(code: 'unsupported_language');
          });
      await expectLater(reader.read(document), throwsFormatException);
    });

    test('unsupported desktop does not call native code', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(PluginTrainerCredentialReader.channel, (
            _,
          ) async {
            fail('Desktop should use manual entry.');
          });
      await expectLater(reader.read(document), throwsFormatException);
    });

    test(
      'rejects empty or oversized input before calling native code',
      () async {
        for (final bytes in [Uint8List(0), Uint8List(4 * 1024 * 1024 + 1)]) {
          await expectLater(
            reader.read(
              PickedTrainerDocument(
                bytes: bytes,
                fileName: 'certificate.jpg',
                contentType: 'image/jpeg',
              ),
            ),
            throwsFormatException,
          );
        }
      },
    );
  });
}
