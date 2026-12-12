import 'media_type.dart';
import 'video_filters.dart';
import 'audio_filters.dart';
import 'image_filters.dart';
import 'conversion_status.dart';
import 'trim_settings.dart';
import 'watermark_settings.dart';
import 'frame_export.dart';
import 'package:flutter/material.dart';

class ConversionTask {
  static int _nextId = 0;
  final String id;
  final String inputPath;
  final String outputPath;
  final MediaType mediaType;
  final String format;
  final int videoQuality;
  final int audioQuality;
  final int audioBitrate;
  final String audioCodec;
  // Video codec settings
  final String videoCodec;
  final int videoBitrate;
  final String videoBitrateMode;
  final VideoFilters videoFilters;
  final AudioFilters audioFilters;
  final ImageFilters imageFilters;
  final bool extractAudioFromVideo;

  /// Modalità di output: conversione standard, estrazione frame o GIF.
  final ConversionMode mode;

  /// Taglio (trim) opzionale del segmento da convertire.
  final TrimSettings trim;

  /// Watermark opzionale applicato al video in output.
  final WatermarkSettings watermark;

  /// Impostazioni per l'estrazione di frame (usate quando [mode] è extractFrames).
  final FrameExtractionSettings frameExtraction;

  /// Impostazioni per la creazione della GIF (usate quando [mode] è makeGif).
  final GifSettings gif;

  ConversionStatus status;
  double progress;
  /// Video frames processed per second when FFmpeg or DRUNet reports it.
  double? processingFps;
  String? error;
  String timeRemaining;
  final DateTime createdAt;
  bool get canPause => status == ConversionStatus.processing;
  bool get canResume => status == ConversionStatus.paused;
  bool get canStop => status == ConversionStatus.processing || status == ConversionStatus.paused;

  ConversionTask({
    required this.inputPath,
    required this.outputPath,
    required this.mediaType,
    required this.format,
    this.videoQuality = 23,
    this.audioQuality = 128,
    this.audioBitrate = 192,
    this.audioCodec = 'aac',
    this.videoCodec = 'libx264',
    this.videoBitrate = 4000,
    this.videoBitrateMode = 'crf',
    required this.videoFilters,
    required this.audioFilters,
    required this.imageFilters,
    this.extractAudioFromVideo = false,
    this.mode = ConversionMode.convert,
    TrimSettings? trim,
    WatermarkSettings? watermark,
    FrameExtractionSettings? frameExtraction,
    GifSettings? gif,
  })  : id = '${DateTime.now().millisecondsSinceEpoch}_${_nextId++}',
        status = ConversionStatus.pending,
        progress = 0.0,
        timeRemaining = 'Waiting',
        createdAt = DateTime.now(),
        trim = trim ?? const TrimSettings(),
        watermark = watermark ?? const WatermarkSettings(),
        frameExtraction = frameExtraction ?? const FrameExtractionSettings(),
        gif = gif ?? const GifSettings();

  String get fileName => inputPath.split('/').last;
  String get outputFileName => outputPath.split('/').last;
  
  String get statusText {
    switch (status) {
      case ConversionStatus.pending:
        return 'Pending';
      case ConversionStatus.processing:
        return 'Processing';
      case ConversionStatus.paused:
        return 'Paused';
      case ConversionStatus.completed:
        return 'Completed';
      case ConversionStatus.failed:
        return 'Failed';
    }
  }

  IconData get mediaTypeIcon => mediaType.icon;

  // Human-readable video codec name
  String get videoCodecName {
    return _getVideoCodecName(videoCodec);
  }

  // Quality label depending on the bitrate mode
  String get videoQualityDescription {
    if (videoBitrateMode == 'crf') {
      return 'CRF: $videoQuality';
    } else {
      return '$videoBitrate kbps';
    }
  }

  // Codec names shared with the format selector
  static String _getVideoCodecName(String codec) {
    switch (codec) {
      case 'libx264':
        return 'H.264 (MPEG-4 AVC)';
      case 'libx265':
        return 'H.265 (HEVC)';
      case 'libvpx':
        return 'VP8 (WebM)';
      case 'libvpx-vp9':
        return 'VP9 (WebM)';
      case 'mpeg4':
        return 'MPEG-4';
      case 'libaom-av1':
        return 'AV1';
      default:
        return codec;
    }
  }

  void pause() {
    if (status == ConversionStatus.processing) {
      status = ConversionStatus.paused;
    }
  }

  void resume() {
    if (status == ConversionStatus.paused) {
      status = ConversionStatus.processing;
    }
  }

  void stop() {
    if (status == ConversionStatus.processing || status == ConversionStatus.paused) {
      status = ConversionStatus.failed;
      error = 'Conversione interrotta dall\'utente';
      timeRemaining = 'Stopped';
    }
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'inputPath': inputPath,
      'outputPath': outputPath,
      'mediaType': mediaType.name,
      'format': format,
      'videoQuality': videoQuality,
      'audioQuality': audioQuality,
      'audioBitrate': audioBitrate,
      'audioCodec': audioCodec,
      'videoCodec': videoCodec,
      'videoBitrate': videoBitrate,
      'videoBitrateMode': videoBitrateMode,
      'videoFilters': videoFilters.toMap(),
      'audioFilters': audioFilters.toMap(),
      'imageFilters': imageFilters.toMap(),
      'mode': mode.name,
      'trim': trim.toMap(),
      'watermark': watermark.toMap(),
      'frameExtraction': frameExtraction.toMap(),
      'gif': gif.toMap(),
      'status': status.toString(),
      'progress': progress,
      'error': error,
      'timeRemaining': timeRemaining,
      'createdAt': createdAt.toIso8601String(),
    };
  }

  static ConversionTask fromMap(Map<String, dynamic> map) {
    final task = ConversionTask(
      inputPath: map['inputPath'],
      outputPath: map['outputPath'],
      mediaType: MediaType.values.firstWhere(
        (e) => e.name == map['mediaType'],
        orElse: () => MediaType.video,
      ),
      format: map['format'],
      videoQuality: map['videoQuality'] ?? 23,
      audioQuality: map['audioQuality'] ?? 128,
      audioBitrate: map['audioBitrate'] ?? 192,
      audioCodec: map['audioCodec'] ?? 'aac',
      videoCodec: map['videoCodec'] ?? 'libx264',
      videoBitrate: map['videoBitrate'] ?? 4000,
      videoBitrateMode: map['videoBitrateMode'] ?? 'crf',
      videoFilters: VideoFilters.fromMap(Map<String, dynamic>.from(map['videoFilters'] ?? {})),
      audioFilters: AudioFilters.fromMap(Map<String, dynamic>.from(map['audioFilters'] ?? {})),
      imageFilters: ImageFilters.fromMap(Map<String, dynamic>.from(map['imageFilters'] ?? {})),
      mode: ConversionMode.fromString(map['mode']?.toString() ?? 'convert'),
      trim: TrimSettings.fromMap(Map<String, dynamic>.from(map['trim'] ?? {})),
      watermark: WatermarkSettings.fromMap(Map<String, dynamic>.from(map['watermark'] ?? {})),
      frameExtraction: FrameExtractionSettings.fromMap(Map<String, dynamic>.from(map['frameExtraction'] ?? {})),
      gif: GifSettings.fromMap(Map<String, dynamic>.from(map['gif'] ?? {})),
    );
    
    task.status = ConversionStatus.values.firstWhere(
      (e) => e.toString() == map['status'],
      orElse: () => ConversionStatus.pending,
    );
    task.progress = map['progress'] ?? 0.0;
    task.error = map['error'];
    task.timeRemaining = map['timeRemaining'] ?? 'Waiting';
    
    return task;
  }
}