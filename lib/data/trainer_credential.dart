/// Qualifications supported by the national sports instructor registry.
enum TrainerQualification {
  professional1('PSC1', '1급 전문스포츠지도사'),
  professional2('PSC2', '2급 전문스포츠지도사'),
  lifestyle1('LSC1', '1급 생활스포츠지도사'),
  lifestyle2('LSC2', '2급 생활스포츠지도사'),
  healthExerciseManager('HEXM', '건강운동관리사'),
  disability1('DSC1', '1급 장애인스포츠지도사'),
  disability2('DSC2', '2급 장애인스포츠지도사'),
  youth('YUSC', '유소년스포츠지도사'),
  senior('OLSC', '노인스포츠지도사');

  const TrainerQualification(this.code, this.label);

  final String code;
  final String label;

  static TrainerQualification? fromCode(Object? code) {
    for (final qualification in values) {
      if (qualification.code == code) return qualification;
    }
    return null;
  }
}

enum TrainerCredentialStatus {
  matched,
  notFound,
  administrativeAction,
  unavailable,
}

/// Server-recorded evidence only. A match never grants trainer access.
class TrainerCredentialVerification {
  const TrainerCredentialVerification({
    required this.id,
    required this.status,
    required this.message,
    this.checkedAt,
    this.details = const [],
  });

  final String id;
  final TrainerCredentialStatus status;
  final DateTime? checkedAt;
  final String message;
  final List<String> details;
}
