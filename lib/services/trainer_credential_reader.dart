import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../data/trainer_credential.dart';
import 'trainer_document_picker.dart';

/// Photo recognition only suggests editable values; it never proves ownership
/// or certificate validity. Only the certificate image belongs in this port.
abstract interface class TrainerCredentialReader {
  Future<TrainerCredentialDraft> read(PickedTrainerDocument document);
}

class TrainerCredentialDraft {
  const TrainerCredentialDraft({
    this.holderName,
    this.credentialNumber,
    this.qualification,
  });

  final String? holderName;
  final String? credentialNumber;
  final TrainerQualification? qualification;

  bool get isEmpty =>
      holderName == null && credentialNumber == null && qualification == null;

  /// Deliberately conservative: unlabeled names, dates, mixed OCR digits and
  /// contradictory fields remain empty for the applicant to fill in.
  factory TrainerCredentialDraft.fromRecognizedText(String text) {
    final lines = text
        .replaceAll('\r', '\n')
        .split('\n')
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .toList();
    final names = <String>{};
    final numbers = <String>{};
    final qualifications = <TrainerQualification>{};
    final namePattern = RegExp(r'^(?:성\s*명|이\s*름)\s*[:：]?\s*(.*)$');
    final numberPattern = RegExp(
      r'^(?:자\s*격\s*(?:증\s*)?(?:발\s*급\s*)?번\s*호|발\s*급\s*번\s*호)\s*[:：]?\s*(.*)$',
    );
    final framedNumber = RegExp(r'^제\s*([0-9][0-9 \t]{2,14}[0-9])\s*호$');

    for (var index = 0; index < lines.length; index++) {
      final line = lines[index];
      final nameMatch = namePattern.firstMatch(line);
      if (nameMatch != null) {
        final candidate = _labeledValue(nameMatch.group(1)!, lines, index);
        // A complete labeled line avoids guessing a minister's name from the
        // signature or interpreting another form label as the holder.
        final compact = candidate.replaceAll(RegExp(r'[ \t]'), '');
        if (RegExp(r'^[가-힣]{2,6}$').hasMatch(compact) &&
            !_formLabels.contains(compact)) {
          names.add(compact);
        }
      }
      final numberMatch = numberPattern.firstMatch(line);
      if (numberMatch != null) {
        final candidate = _labeledValue(numberMatch.group(1)!, lines, index);
        _addNumber(numbers, candidate);
      }
      final framed = framedNumber.firstMatch(line);
      if (framed != null) _addNumber(numbers, framed.group(1)!);

      final compact = line.replaceAll(RegExp(r'\s'), '');
      for (final qualification in TrainerQualification.values) {
        final label = qualification.label.replaceAll(' ', '');
        final match = compact.indexOf(label);
        final matchesLabel =
            match >= 0 &&
            (match == 0 || !RegExp(r'[0-9]').hasMatch(compact[match - 1]));
        final reversedLabel = RegExp(r'^[12]급').hasMatch(label)
            ? '${label.substring(2)}(${label.substring(0, 2)})'
            : null;
        if (matchesLabel ||
            (reversedLabel != null && compact.contains(reversedLabel))) {
          qualifications.add(qualification);
        }
      }
    }
    return TrainerCredentialDraft(
      holderName: names.length == 1 ? names.single : null,
      credentialNumber: numbers.length == 1 ? numbers.single : null,
      qualification: qualifications.length == 1 ? qualifications.single : null,
    );
  }

  static const _formLabels = {
    '성명',
    '이름',
    '생년월일',
    '자격번호',
    '자격증번호',
    '발급번호',
    '자격등급',
    '자격종목',
    '자격구분',
    '자격증구분',
    '자격증',
    '종목',
    '발급일',
    '취득일',
    '주소',
  };

  static String _labeledValue(String value, List<String> lines, int index) =>
      value.isNotEmpty
      ? value
      : index + 1 < lines.length
      ? lines[index + 1]
      : '';

  static void _addNumber(Set<String> numbers, String value) {
    final framed = RegExp(r'^제\s*(.*?)\s*호$').firstMatch(value);
    final candidate = (framed?.group(1) ?? value).replaceAll(
      RegExp(r'[ \t]'),
      '',
    );
    if (RegExp(r'^[0-9]{4,8}$').hasMatch(candidate)) numbers.add(candidate);
  }
}

/// The native adapters use bundled ML Kit Korean recognition on Android and
/// Apple's Vision on supported iOS versions. Images stay on the device.
class PluginTrainerCredentialReader implements TrainerCredentialReader {
  const PluginTrainerCredentialReader();

  static const channel = MethodChannel('com.teampara.setflow/credential_ocr');

  @override
  Future<TrainerCredentialDraft> read(PickedTrainerDocument document) async {
    if (kIsWeb ||
        (defaultTargetPlatform != TargetPlatform.android &&
            defaultTargetPlatform != TargetPlatform.iOS)) {
      throw const FormatException('이 기기에서는 사진을 자동으로 읽을 수 없어요. 직접 입력해주세요.');
    }
    if (document.bytes.isEmpty || document.bytes.length > 4 * 1024 * 1024) {
      throw const FormatException('4MB 이하의 자격증 사진을 선택해주세요.');
    }
    try {
      final text = await channel.invokeMethod<String>('recognize', {
        'bytes': document.bytes,
      });
      return TrainerCredentialDraft.fromRecognizedText(text ?? '');
    } on MissingPluginException {
      throw const FormatException('사진을 자동으로 읽을 수 없어요. 직접 입력해주세요.');
    } on PlatformException {
      throw const FormatException('사진의 글자를 읽지 못했어요. 직접 입력하거나 다시 촬영해주세요.');
    }
  }
}
