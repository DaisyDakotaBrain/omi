/// A finalized capture transcript — the local-store record for T-Omi.
///
/// Sub-project 2 will map this onto the canonical Drive artifact for Cadence;
/// here it's just persisted locally and listed on the home screen.
library;

class Transcript {
  final String id;
  final String deviceId;
  final DateTime startedAt;
  final DateTime finishedAt;
  final String language;
  final String text;

  const Transcript({
    required this.id,
    required this.deviceId,
    required this.startedAt,
    required this.finishedAt,
    required this.language,
    required this.text,
  });

  bool get isEmpty => text.trim().isEmpty;

  Transcript copyWith({
    String? id,
    String? deviceId,
    DateTime? startedAt,
    DateTime? finishedAt,
    String? language,
    String? text,
  }) =>
      Transcript(
        id: id ?? this.id,
        deviceId: deviceId ?? this.deviceId,
        startedAt: startedAt ?? this.startedAt,
        finishedAt: finishedAt ?? this.finishedAt,
        language: language ?? this.language,
        text: text ?? this.text,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'deviceId': deviceId,
        'startedAt': startedAt.toUtc().toIso8601String(),
        'finishedAt': finishedAt.toUtc().toIso8601String(),
        'language': language,
        'text': text,
      };

  factory Transcript.fromJson(Map<String, dynamic> j) => Transcript(
        id: j['id'] as String,
        deviceId: j['deviceId'] as String,
        startedAt: DateTime.parse(j['startedAt'] as String),
        finishedAt: DateTime.parse(j['finishedAt'] as String),
        language: j['language'] as String,
        text: j['text'] as String,
      );
}
