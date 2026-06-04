/// A finalized capture transcript — the local-store record for T-Omi.
///
/// Sub-project 2 will map this onto the canonical Drive artifact for Cadence;
/// here it's just persisted locally and listed on the home screen.
library;

enum UploadStatus { pending, held, uploaded, errored }

UploadStatus _statusFrom(String? s) {
  if (s == null) return UploadStatus.pending;
  return UploadStatus.values.firstWhere(
    (e) => e.name == s,
    orElse: () => UploadStatus.pending,
  );
}

class Transcript {
  final String id;
  final String deviceId;
  final DateTime startedAt;
  final DateTime finishedAt;
  final String language;
  final String text;
  final UploadStatus status;
  final List<String> tags;
  final String? note;
  final DateTime? uploadedAt;
  final int attempts;

  const Transcript({
    required this.id,
    required this.deviceId,
    required this.startedAt,
    required this.finishedAt,
    required this.language,
    required this.text,
    this.status = UploadStatus.pending,
    this.tags = const [],
    this.note,
    this.uploadedAt,
    this.attempts = 0,
  });

  bool get isEmpty => text.trim().isEmpty;

  Transcript copyWith({
    String? id,
    String? deviceId,
    DateTime? startedAt,
    DateTime? finishedAt,
    String? language,
    String? text,
    UploadStatus? status,
    List<String>? tags,
    String? note,
    DateTime? uploadedAt,
    int? attempts,
  }) =>
      Transcript(
        id: id ?? this.id,
        deviceId: deviceId ?? this.deviceId,
        startedAt: startedAt ?? this.startedAt,
        finishedAt: finishedAt ?? this.finishedAt,
        language: language ?? this.language,
        text: text ?? this.text,
        status: status ?? this.status,
        tags: tags ?? this.tags,
        note: note ?? this.note,
        uploadedAt: uploadedAt ?? this.uploadedAt,
        attempts: attempts ?? this.attempts,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'deviceId': deviceId,
        'startedAt': startedAt.toUtc().toIso8601String(),
        'finishedAt': finishedAt.toUtc().toIso8601String(),
        'language': language,
        'text': text,
        'status': status.name,
        'tags': tags,
        'note': note,
        'uploadedAt': uploadedAt?.toUtc().toIso8601String(),
        'attempts': attempts,
      };

  factory Transcript.fromJson(Map<String, dynamic> j) => Transcript(
        id: j['id'] as String,
        deviceId: j['deviceId'] as String,
        startedAt: DateTime.parse(j['startedAt'] as String),
        finishedAt: DateTime.parse(j['finishedAt'] as String),
        language: j['language'] as String,
        text: j['text'] as String,
        status: _statusFrom(j['status'] as String?),
        tags: (j['tags'] as List?)?.map((e) => e as String).toList() ?? const [],
        note: j['note'] as String?,
        uploadedAt: j['uploadedAt'] == null
            ? null
            : DateTime.parse(j['uploadedAt'] as String),
        attempts: (j['attempts'] as int?) ?? 0,
      );
}
