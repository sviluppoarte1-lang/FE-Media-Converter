/// Modalità di output della conversione.
enum ConversionMode {
  /// Conversione standard (video/audio/immagine verso il formato target).
  convert,

  /// Estrazione di singoli frame dal video come immagini.
  extractFrames,

  /// Creazione di una GIF animata da un segmento del video.
  makeGif;

  static ConversionMode fromString(String value) {
    return ConversionMode.values.firstWhere(
      (e) => e.name == value,
      orElse: () => ConversionMode.convert,
    );
  }
}

/// Impostazioni per l'estrazione di frame dal video.
class FrameExtractionSettings {
  /// Max numero di frame da estrarre (0 = senza limite).
  final int maxFrames;

  /// Prefisso dei file di output (es. `frame_`).
  final String prefix;

  /// Intervallo in secondi tra un frame estratto e il successivo
  /// (usato quando la detection si basa su timestamp fissi invece delle scene).
  final double intervalSeconds;

  /// Usa la detection delle scene per scegliere i timestamp dei frame
  /// (richiede SceneDetectionService); se false usa [intervalSeconds].
  final bool useSceneDetection;

  const FrameExtractionSettings({
    this.maxFrames = 50,
    this.prefix = 'frame_',
    this.intervalSeconds = 1.0,
    this.useSceneDetection = true,
  });

  Map<String, dynamic> toMap() {
    return {
      'maxFrames': maxFrames,
      'prefix': prefix,
      'intervalSeconds': intervalSeconds,
      'useSceneDetection': useSceneDetection,
    };
  }

  factory FrameExtractionSettings.fromMap(Map<String, dynamic> map) {
    return FrameExtractionSettings(
      maxFrames: (map['maxFrames'] as num?)?.toInt() ?? 50,
      prefix: map['prefix'] as String? ?? 'frame_',
      intervalSeconds: (map['intervalSeconds'] as num?)?.toDouble() ?? 1.0,
      useSceneDetection: map['useSceneDetection'] as bool? ?? true,
    );
  }
}

/// Impostazioni per la creazione di una GIF animata.
class GifSettings {
  /// Inizio del segmento in secondi (0 = dall'inizio).
  final double startSeconds;

  /// Fine del segmento in secondi (0 = fino alla fine del file).
  final double endSeconds;

  /// Frame per secondo della GIF (tipicamente 8-15).
  final int fps;

  /// Larghezza target della GIF in pixel (0 = usa la larghezza sorgente).
  final int width;

  const GifSettings({
    this.startSeconds = 0.0,
    this.endSeconds = 5.0,
    this.fps = 12,
    this.width = 480,
  });

  bool get isValid => startSeconds >= 0 && endSeconds > startSeconds;

  GifSettings copyWith({
    double? startSeconds,
    double? endSeconds,
    int? fps,
    int? width,
  }) {
    return GifSettings(
      startSeconds: startSeconds ?? this.startSeconds,
      endSeconds: endSeconds ?? this.endSeconds,
      fps: fps ?? this.fps,
      width: width ?? this.width,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'startSeconds': startSeconds,
      'endSeconds': endSeconds,
      'fps': fps,
      'width': width,
    };
  }

  factory GifSettings.fromMap(Map<String, dynamic> map) {
    return GifSettings(
      startSeconds: (map['startSeconds'] as num?)?.toDouble() ?? 0.0,
      endSeconds: (map['endSeconds'] as num?)?.toDouble() ?? 5.0,
      fps: (map['fps'] as num?)?.toInt() ?? 12,
      width: (map['width'] as num?)?.toInt() ?? 480,
    );
  }
}