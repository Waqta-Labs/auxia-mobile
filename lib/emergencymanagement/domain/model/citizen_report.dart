import 'package:equatable/equatable.dart';

import '../../../shared/domain/geo_point.dart';

/// Kind of help asked with the SOS (report 6.2.2: Médico, Rescate, Víveres).
enum HelpCategory {
  medical('MEDICAL', 'Médico'),
  rescue('RESCUE', 'Rescate'),
  supplies('SUPPLIES', 'Víveres');

  const HelpCategory(this.code, this.spanishLabel);

  /// Code sent to the backend.
  final String code;

  /// Word used in the report text, always in Spanish for the NLP model.
  final String spanishLabel;

  static HelpCategory fromCode(String code) =>
      HelpCategory.values.firstWhere((category) => category.code == code);
}

/// Access conditions of the emergency detail (A_04, "Estado de acceso").
enum AccessCondition {
  roadBlocked('ROAD_BLOCKED', 'vía bloqueada'),
  noDrinkingWater('NO_DRINKING_WATER', 'sin agua potable'),
  noCellSignal('NO_CELL_SIGNAL', 'sin señal celular'),
  damagedBuilding('DAMAGED_BUILDING', 'edificio dañado');

  const AccessCondition(this.code, this.spanishText);

  final String code;
  final String spanishText;

  static AccessCondition fromCode(String code) =>
      AccessCondition.values.firstWhere((condition) => condition.code == code);
}

/// Optional detail added on A_04 when there is time.
final class EmergencyDetail extends Equatable {
  const EmergencyDetail({
    this.children = 0,
    this.elderly = 0,
    this.injured = 0,
    this.accessConditions = const {},
    this.audioPath,
    this.photoPath,
  }) : assert(children >= 0 && elderly >= 0 && injured >= 0, 'negative');

  static const int maxPeople = 99;

  final int children;
  final int elderly;
  final int injured;
  final Set<AccessCondition> accessConditions;

  /// Local files of the quick evidence (5 s audio and photo).
  final String? audioPath;
  final String? photoPath;

  bool get isEmpty =>
      !describesSituation && audioPath == null && photoPath == null;

  /// Whether it says something the report text can carry: people or access.
  /// The photo and the audio travel as attachments, not as text.
  bool get describesSituation =>
      children > 0 || elderly > 0 || injured > 0 || accessConditions.isNotEmpty;

  EmergencyDetail copyWith({
    int? children,
    int? elderly,
    int? injured,
    Set<AccessCondition>? accessConditions,
    String? Function()? audioPath,
    String? Function()? photoPath,
  }) => EmergencyDetail(
    children: children ?? this.children,
    elderly: elderly ?? this.elderly,
    injured: injured ?? this.injured,
    accessConditions: accessConditions ?? this.accessConditions,
    audioPath: audioPath != null ? audioPath() : this.audioPath,
    photoPath: photoPath != null ? photoPath() : this.photoPath,
  );

  @override
  List<Object?> get props => [
    children,
    elderly,
    injured,
    accessConditions,
    audioPath,
    photoPath,
  ];
}

/// Steps a citizen report goes through (report 6.2.5, navigation by state).
enum CitizenReportStatus {
  /// Saved on the device ("Guardado en dispositivo").
  saved,

  /// Handed to a nearby phone over Mesh, which will upload it when it has
  /// signal ("Enviado por Mesh"). The backend does not have it yet, and there
  /// is no confirmation that it will: this phone still sends it on its own.
  sentByMesh,

  /// Being sent ("Transmitiendo…").
  transmitting,

  /// Accepted by the backend but not prioritized yet (no zone, or a zone
  /// without score). The report has no "Recibido" step: it stays on the
  /// second one, labelled "Recibido · esperando prioridad", and the app
  /// keeps asking (plan D2).
  received,

  /// Prioritized by the AI ("Prioridad crítica · 94 de 100").
  prioritized,

  /// An authority of the Centro de Mando approved a plan for the zone after
  /// the SOS arrived, and no brigade has taken it yet ("Aceptado por el
  /// centro de mando · 14:32").
  accepted,

  /// A brigade is on the way ("Brigada en camino", with the ETA if known).
  brigadeOnTheWay;

  static CitizenReportStatus fromName(String name) =>
      CitizenReportStatus.values.firstWhere((status) => status.name == name);

  /// How many of the four progress segments of A_05 are filled.
  int get completedSteps => switch (this) {
    saved => 1,
    sentByMesh || transmitting || received => 2,
    prioritized || accepted => 3,
    brigadeOnTheWay => 4,
  };
}

/// SOS report of a citizen (A_03 to A_05).
final class CitizenReport extends Equatable {
  const CitizenReport({
    required this.id,
    required this.code,
    required this.category,
    required this.reportedAt,
    required this.status,
    this.location,
    this.detail = const EmergencyDetail(),
    this.score,
    this.etaMinutes,
    this.acceptedAt,
  });

  /// Id generated on the device; the backend uses it to avoid duplicates.
  final String id;

  /// Short code shown to the citizen, such as SR-0412.
  final String code;
  final HelpCategory category;
  final DateTime reportedAt;
  final CitizenReportStatus status;
  final GeoPoint? location;
  final EmergencyDetail detail;

  /// Urgency Score of the zone of the report, once prioritized.
  final double? score;

  /// Minutes until the brigade arrives, once assigned.
  final int? etaMinutes;

  /// When the Centro de Mando accepted the SOS, once accepted or with the
  /// brigade on the way.
  final DateTime? acceptedAt;

  /// Whether the backend does not have it yet, so the detail can be added to
  /// it (also when a nearby phone already carries it over Mesh).
  bool get isUnsent =>
      status == CitizenReportStatus.saved ||
      status == CitizenReportStatus.sentByMesh;

  CitizenReport withDetail(EmergencyDetail detail) => _copy(detail: detail);

  CitizenReport withLocation(GeoPoint location) => _copy(location: location);

  CitizenReport withStatus(
    CitizenReportStatus status, {
    double? score,
    int? etaMinutes,
    DateTime? acceptedAt,
  }) => _copy(
    status: status,
    score: score,
    etaMinutes: etaMinutes,
    acceptedAt: acceptedAt,
    // The ETA belongs to a brigade on the way only.
    clearEta: status != CitizenReportStatus.brigadeOnTheWay,
    // The acceptance belongs to a plan that is still to be delivered.
    clearAcceptance:
        status != CitizenReportStatus.accepted &&
        status != CitizenReportStatus.brigadeOnTheWay,
  );

  CitizenReport _copy({
    EmergencyDetail? detail,
    GeoPoint? location,
    CitizenReportStatus? status,
    double? score,
    int? etaMinutes,
    DateTime? acceptedAt,
    bool clearEta = false,
    bool clearAcceptance = false,
  }) => CitizenReport(
    id: id,
    code: code,
    category: category,
    reportedAt: reportedAt,
    status: status ?? this.status,
    location: location ?? this.location,
    detail: detail ?? this.detail,
    score: score ?? this.score,
    etaMinutes: clearEta ? null : etaMinutes ?? this.etaMinutes,
    acceptedAt: clearAcceptance ? null : acceptedAt ?? this.acceptedAt,
  );

  /// Free text for the backend, which structures field reports with its NLP
  /// model (US-01, US-02). It is always written in Spanish, the operational
  /// language of the report, whatever the language of the interface.
  String toReportText() => describe(category, detail, location);

  /// Text of a detail added after the SOS already left the device.
  String toFollowUpText() =>
      'Detalle adicional del reporte $code. '
      '${describe(category, detail, location)}';

  static String describe(
    HelpCategory category,
    EmergencyDetail detail,
    GeoPoint? location,
  ) {
    final parts = <String>['SOS ${category.spanishLabel}.'];
    final people = [
      if (detail.children > 0) _count(detail.children, 'niño', 'niños'),
      if (detail.elderly > 0)
        _count(detail.elderly, 'adulto mayor', 'adultos mayores'),
      if (detail.injured > 0) _count(detail.injured, 'herido', 'heridos'),
    ];
    if (people.isNotEmpty) {
      parts.add('Necesitan ayuda ${_join(people)}.');
    }
    if (detail.accessConditions.isNotEmpty) {
      final conditions = [
        for (final condition in AccessCondition.values)
          if (detail.accessConditions.contains(condition))
            condition.spanishText,
      ];
      final sentence = _join(conditions);
      parts.add('${sentence[0].toUpperCase()}${sentence.substring(1)}.');
    }
    if (location != null) {
      parts.add('Ubicación GPS ${location.format()}.');
    }
    return parts.join(' ');
  }

  static String _count(int value, String singular, String plural) =>
      '$value ${value == 1 ? singular : plural}';

  static String _join(List<String> items) => items.length == 1
      ? items.single
      : '${items.sublist(0, items.length - 1).join(', ')} y ${items.last}';

  @override
  List<Object?> get props => [
    id,
    code,
    category,
    reportedAt,
    status,
    location,
    detail,
    score,
    etaMinutes,
    acceptedAt,
  ];
}

/// Quick evidence of an SOS that is uploaded after it (A_04): at most one
/// photo and one audio per SOS.
enum EvidenceKind {
  photo('PHOTO'),
  audio('AUDIO');

  const EvidenceKind(this.code);

  /// Value of `type` in the backend.
  final String code;

  static EvidenceKind fromCode(String code) =>
      EvidenceKind.values.firstWhere((kind) => kind.code == code);
}
