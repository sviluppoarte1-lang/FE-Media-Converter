/// Posizioni supportate per il watermark nell'overlay FFmpeg.
enum WatermarkPosition {
  topLeft,
  topRight,
  bottomLeft,
  bottomRight,
  center;

  static WatermarkPosition fromString(String value) {
    return WatermarkPosition.values.firstWhere(
      (e) => e.name == value,
      orElse: () => WatermarkPosition.bottomRight,
    );
  }
}

/// Impostazioni per l'applicazione di un watermark (immagine o breve clip
/// video) tramite il filtro `overlay`/`movie` di FFmpeg.
class WatermarkSettings {
  final bool enabled;

  /// Percorso del file watermark (immagine PNG/JPEG o video).
  final String? sourcePath;

  /// Posizione sul frame video.
  final WatermarkPosition position;

  /// Opacità del watermark (0.0 = trasparente, 1.0 = opaco).
  final double opacity;

  /// Scala relativa alla larghezza del video sorgente (0.2 = 20%).
  final double scale;

  const WatermarkSettings({
    this.enabled = false,
    this.sourcePath,
    this.position = WatermarkPosition.bottomRight,
    this.opacity = 1.0,
    this.scale = 0.25,
  });

  bool get isValid => enabled && sourcePath != null && sourcePath!.isNotEmpty;

  WatermarkSettings copyWith({
    bool? enabled,
    String? sourcePath,
    WatermarkPosition? position,
    double? opacity,
    double? scale,
  }) {
    return WatermarkSettings(
      enabled: enabled ?? this.enabled,
      sourcePath: sourcePath ?? this.sourcePath,
      position: position ?? this.position,
      opacity: opacity ?? this.opacity,
      scale: scale ?? this.scale,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'enabled': enabled,
      'sourcePath': sourcePath,
      'position': position.name,
      'opacity': opacity,
      'scale': scale,
    };
  }

  factory WatermarkSettings.fromMap(Map<String, dynamic> map) {
    return WatermarkSettings(
      enabled: map['enabled'] == true,
      sourcePath: map['sourcePath'] as String?,
      position: WatermarkPosition.fromString(map['position']?.toString() ?? ''),
      opacity: (map['opacity'] as num?)?.toDouble() ?? 1.0,
      scale: (map['scale'] as num?)?.toDouble() ?? 0.25,
    );
  }
}