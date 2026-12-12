/// Impostazioni di taglio (trim) del media.
///
/// Quando [enabled] è true, la conversione estrae solo il segmento
/// compreso tra [startSeconds] e [endSeconds]. Se [losslessCopy] è true
/// il taglio viene eseguito con `-c copy` (nessuna ricodifica, massima
/// velocità); in caso contrario il segmento viene ricodificato per una
/// precisione al frame.
class TrimSettings {
  final bool enabled;

  /// Inizio del segmento in secondi (0 = dall'inizio).
  final double startSeconds;

  /// Fine del segmento in secondi (0 = fino alla fine del file).
  final double endSeconds;

  /// Usa `-c copy` per un taglio lossless senza ricodifica.
  final bool losslessCopy;

  const TrimSettings({
    this.enabled = false,
    this.startSeconds = 0.0,
    this.endSeconds = 0.0,
    this.losslessCopy = true,
  });

  /// Durata effettiva del segmento in secondi.
  double get durationSeconds => endSeconds > startSeconds ? endSeconds - startSeconds : 0.0;

  bool get isValid => enabled && durationSeconds > 0;

  TrimSettings copyWith({
    bool? enabled,
    double? startSeconds,
    double? endSeconds,
    bool? losslessCopy,
  }) {
    return TrimSettings(
      enabled: enabled ?? this.enabled,
      startSeconds: startSeconds ?? this.startSeconds,
      endSeconds: endSeconds ?? this.endSeconds,
      losslessCopy: losslessCopy ?? this.losslessCopy,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'enabled': enabled,
      'startSeconds': startSeconds,
      'endSeconds': endSeconds,
      'losslessCopy': losslessCopy,
    };
  }

  factory TrimSettings.fromMap(Map<String, dynamic> map) {
    return TrimSettings(
      enabled: map['enabled'] == true,
      startSeconds: (map['startSeconds'] as num?)?.toDouble() ?? 0.0,
      endSeconds: (map['endSeconds'] as num?)?.toDouble() ?? 0.0,
      losslessCopy: map['losslessCopy'] != false,
    );
  }
}