import 'dart:io';

import 'package:video_converter_pro/models/frame_export.dart';
import 'package:video_converter_pro/models/watermark_settings.dart';
import 'package:video_converter_pro/utils/app_log.dart';

/// Funzioni pure per la costruzione dei comandi FFmpeg.
///
/// Estratte da [FFmpegService] in questo modulo dedicato così da essere
/// testabili senza istanziare il service (punto M4 del report di audit).
/// Le funzioni qui non devono dipendere da stato d'istanza né fare I/O
/// (salvo lettura della piattaforma per i thread, con injection nei test).

// ---------------------------------------------------------------------------
// Filtri: mapping preset → stringa filtro FFmpeg
// ---------------------------------------------------------------------------

/// Filtro `curves` per il color grading. Solo preset FFmpeg validi.
String curvesFilter(String preset) {
  switch (preset) {
    case 'contrast':
      return 'curves=preset=strong_contrast';
    case 'vivid':
      return 'curves=preset=increase_contrast';
    case 'cinematic':
      return 'curves=preset=medium_contrast';
    case 'lighter':
      return 'curves=preset=lighter';
    case 'darker':
      return 'curves=preset=darker';
    case 'vintage':
      return 'curves=preset=vintage';
    case 'linear_contrast':
      return 'curves=preset=linear_contrast';
    default:
      return '';
  }
}

/// Filtro per i profili colore.
String colorProfileFilter(String profile) {
  switch (profile) {
    case 'vivid':
      // Profilo vivace: aumenta saturazione e contrasto
      return 'eq=saturation=1.3:contrast=1.1';
    case 'cinematic':
      // Profilo cinematografico: contrasto aumentato, saturazione leggermente ridotta
      return 'eq=contrast=1.15:saturation=0.95:gamma=1.05';
    case 'bw':
      // Bianco e nero
      return 'hue=s=0';
    case 'sepia':
      // Effetto seppia
      return 'colorchannelmixer=.393:.769:.189:0:.349:.686:.168:0:.272:.534:.131';
    case 'cool':
      // Tonalità fredde (blu)
      return 'colorbalance=rs=0.9:gs=1.0:bs=1.1';
    case 'warm':
      // Tonalità calde (arancione/rosso)
      return 'colorbalance=rs=1.1:gs=1.0:bs=0.9';
    default:
      return '';
  }
}

/// Deinterlacing: disattivato quando si usa la GPU (hw decoder lo gestisce).
String deinterlaceFilter(bool usingGpu) {
  if (usingGpu) return '';
  return 'yadif=0:-1:0';
}

/// Filtro di stabilizzazione video.
const String stabilizationFilter = 'deshake=rx=16:ry=16';

// ---------------------------------------------------------------------------
// Semplificazione catena filtri
// ---------------------------------------------------------------------------

/// Semplifica la catena di filtri per evitare blocchi.
/// Rimuove filtri troppo pesanti e limita il numero totale.
String simplifyFilterChain(String filterChain) {
  if (filterChain.isEmpty) return filterChain;

  final filters = filterChain.split(',');
  final simplified = <String>[];
  int filterCount = 0;
  const maxFilters = 5; // Limite massimo di filtri per evitare blocchi

  for (final filter in filters) {
    final trimmed = filter.trim();
    if (trimmed.isEmpty) continue;

    // Salta filtri troppo pesanti o complessi
    if (trimmed.contains('nlmeans')) {
      // nlmeans è troppo pesante, salta
      appLog('   Rimuovendo nlmeans dalla catena (troppo pesante)');
      continue;
    }

    if (trimmed.contains('zscale') && filterChain.contains('tonemap')) {
      // HDR tone mapping è troppo complesso, salta
      appLog('   Rimuovendo HDR tone mapping dalla catena (troppo pesante)');
      continue;
    }

    // Limita il numero totale di filtri
    if (filterCount >= maxFilters) {
      appLog('   Limite filtri raggiunto ($maxFilters), saltando filtri aggiuntivi');
      break;
    }

    simplified.add(trimmed);
    filterCount++;
  }

  return simplified.join(',');
}

/// Combina più stage di filtri in un'unica catena FFmpeg.
String combineFilterStages(List<List<String>> stages) {
  final allFilters = <String>[];
  for (final stage in stages) {
    allFilters.addAll(stage);
  }

  if (allFilters.isEmpty) return '';
  return allFilters.join(',');
}

// ---------------------------------------------------------------------------
// Retry policy: comandi "safe" da riprovare quando l'hardware fallisce
// ---------------------------------------------------------------------------

/// Rimuove le opzioni di encoding hardware che alcuni driver NVIDIA
/// (in particolare NVENC su driver 580/590) rifiutano, insieme al loro
/// valore. Mantiene la struttura del comando originale.
List<String> safeHardwareRetryCommand(List<String> original) {
  final dropWithValue = <String>{
    '-preset',
    '-rc',
    '-rc-lookahead',
    '-temporal-aq',
    '-spatial-aq',
    '-aq-strength',
    '-multipass',
    '-b_ref_mode',
    '-surfaces',
    '-look_ahead',
    '-look_ahead_depth',
    '-trellis',
    '-async_depth',
    '-preanalysis',
    '-preanalysis_quality',
    '-enforce_hrd',
    '-ref',
    '-bf',
    '-rc_mode',
    '-compression_level',
    '-low_power',
    '-max_frame_size',
    '-usage',
    '-quality',
    '-zerolatency',
    '-gpu',
    '-global_quality',
    '-qp',
    '-realtime',
    '-allow_sw',
  };
  final out = <String>[];
  for (var i = 0; i < original.length; i++) {
    final token = original[i];
    if (dropWithValue.contains(token)) {
      i += 1; // salta anche il valore associato
      continue;
    }
    out.add(token);
  }
  return out;
}

/// Retry minimale: ripulisce le opzioni hardware e force un codec h264
/// di default per il backend GPU rilevato.
List<String> minimalGpuRetryCommand(List<String> original) {
  final out = safeHardwareRetryCommand(original);
  final cidx = out.indexOf('-c:v');
  if (cidx >= 0 && cidx + 1 < out.length) {
    final current = out[cidx + 1];
    if (current.contains('nvenc')) {
      out[cidx + 1] = 'h264_nvenc';
    } else if (current.contains('qsv')) {
      out[cidx + 1] = 'h264_qsv';
    } else if (current.contains('amf')) {
      out[cidx + 1] = 'h264_amf';
    } else if (current.contains('vaapi')) {
      out[cidx + 1] = 'h264_vaapi';
    }
  }
  return out;
}

/// Fallback CPU: sostituisce il codec video hardware con libx264 e ripulisce
/// le opzioni GPU non supportate su CPU.
List<String> cpuFallbackRetryCommand(List<String> original) {
  final out = <String>[];
  for (var i = 0; i < original.length; i++) {
    final t = original[i];
    if (t == '-c:v') {
      out.add(t);
      out.add('libx264');
      i += 1; // scarta il codec hardware originale
      continue;
    }
    out.add(t);
  }
  return safeHardwareRetryCommand(out);
}

// ---------------------------------------------------------------------------
// Preset encoder per backend GPU
// ---------------------------------------------------------------------------

/// Preset NVENC (p1..p7). Default 'p4' per preset non riconosciuto.
String nvencPreset(String preset) {
  switch (preset) {
    case 'fast':
      return 'p1';
    case 'medium':
      return 'p4';
    case 'slow':
      return 'p6';
    case 'high_quality':
      return 'p7';
    default:
      return 'p4';
  }
}

/// Preset Intel QSV. Default 'medium' per preset non riconosciuto.
String qsvPreset(String preset) {
  switch (preset) {
    case 'fast':
      return 'veryfast';
    case 'medium':
      return 'medium';
    case 'slow':
      return 'slow';
    case 'high_quality':
      return 'veryslow';
    default:
      return 'medium';
  }
}

/// Preset AMD AMF. Default 'balanced' per preset non riconosciuto.
String amfPreset(String preset) {
  switch (preset) {
    case 'fast':
      return 'speed';
    case 'medium':
      return 'balanced';
    case 'slow':
      return 'quality';
    case 'high_quality':
      return 'quality';
    default:
      return 'balanced';
  }
}

/// Preset VAAPI (valore numerico). Default '4' per preset non riconosciuto.
String vaapiPreset(String preset) {
  switch (preset) {
    case 'fast':
      return '1';
    case 'medium':
      return '4';
    case 'slow':
      return '6';
    case 'high_quality':
      return '8';
    default:
      return '4';
  }
}

// ---------------------------------------------------------------------------
// Pixel format e thread
// ---------------------------------------------------------------------------

/// Pixel format ottimale per il codec. Preserva l'originale (null) per i
/// codec software; i backend hardware usano nv12 tranne VideoToolbox.
String? optimalPixelFormat(String codec, bool useGpu) {
  // Per codec software, preserva il formato originale invece di forzare yuv420p
  // La conversione può causare problemi di luminosità
  if (!useGpu) {
    return null; // Preserva originale
  }

  // Per codec hardware, usa il formato richiesto ma solo se necessario
  if (codec.contains('nvenc')) {
    // NVENC supporta nv12 (YUV420) e p010le (10-bit); preserva tranne necessità
    return 'nv12';
  } else if (codec.contains('qsv')) {
    return 'nv12';
  } else if (codec.contains('amf')) {
    return 'nv12';
  } else if (codec.contains('vaapi')) {
    return 'nv12';
  } else if (codec.contains('videotoolbox')) {
    // VideoToolbox gestisce automaticamente
    return null;
  }

  // Fallback: preserva originale invece di forzare yuv420p
  return null;
}

/// Numero di thread FFmpeg sicuri da usare.
/// [processorCount] permette l'iniezione nei test (default: piattaforme reale).
/// 0 = automatico: tutti i logical processor (o la metà suggerita su GPU).
int safeThreadCount({
  required int requestedThreads,
  required bool usingGpu,
  int? processorCount,
}) {
  final platform = (processorCount ?? Platform.numberOfProcessors).clamp(1, 256);
  final gpuSuggested = (platform / 2).round().clamp(2, 16);
  // 0 = automatico: usa tutti i logical processor (vecchi e nuovi CPU, laptop e workstation)
  if (requestedThreads == 0) {
    final chosen = usingGpu ? gpuSuggested : platform;
    appLog(
      'Thread FFmpeg (-threads): $chosen (tutti i logical processor; '
      'GPU encode: $usingGpu)',
    );
    return chosen;
  }
  final cappedMax = usingGpu ? gpuSuggested : platform;
  final capped = requestedThreads.clamp(1, cappedMax);
  appLog(
    'Thread FFmpeg: $capped (richiesti: $requestedThreads, max: $cappedMax)',
  );
  return capped;
}

// ---------------------------------------------------------------------------
// Timecode e taglio (trim)
// ---------------------------------------------------------------------------

/// Rimuove zeri finali e il punto decimale superfluo da un numero con al più
/// 3 decimali, per ottenere argomenti FFmpeg puliti (es. `12.500` → `12.5`).
String _trimNumberFormat(double value) {
  final s = value.toStringAsFixed(3);
  if (!s.contains('.')) return s;
  return s.replaceAll(RegExp(r'\.?0+$'), '');
}

/// Converte un timecode testuale in secondi (double), oppure restituisce null.
///
/// Formati accettati: `SS`, `MM:SS`, `HH:MM:SS`, con eventuali decimalli
/// (`HH:MM:SS.mmm`). Un valore numerico semplice (es. `12.5`) è considerato
/// già in secondi. I valori negativi o malformati restituiscono null.
double? parseTimecode(String text) {
  final t = text.trim();
  if (t.isEmpty) return null;

  final parts = t.split(':');
  if (parts.length > 3) return null;

  double total = 0.0;
  var multiplier = 1.0; // parte dalla frazione più piccola (secondi)
  for (final part in parts.reversed) {
    final value = double.tryParse(part);
    if (value == null || value < 0) return null;
    total += value * multiplier;
    multiplier *= 60.0;
  }
  return total;
}

/// Formatta i secondi in una stringa `HH:MM:SS` per la UI.
String formatTimecode(double seconds) {
  if (seconds < 0) seconds = 0;
  final h = (seconds ~/ 3600).toInt();
  final m = ((seconds % 3600) ~/ 60).toInt();
  final s = (seconds % 60).floor().toInt();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(h)}:${two(m)}:${two(s)}';
}

/// Opzioni FFmpeg per il taglio di un segmento.
///
/// Restituisce `['-ss', INIZIO, '-t', DURATA]` quando l'inizio è positivo,
/// altrimenti `['-t', DURATA]`. Se il segmento non è valido restituisce
/// una lista vuota. Le opzioni vanno inserite prima dell'input (`-i`) e
/// `-to` NON viene mai usato (si comporterebbe in modo relatif al seek).
List<String> buildTrimInputOptions({
  required double startSeconds,
  required double endSeconds,
}) {
  if (endSeconds <= startSeconds || startSeconds < 0) return const [];
  final duration = endSeconds - startSeconds;
  if (startSeconds <= 0) {
    return ['-t', _trimNumberFormat(duration)];
  }
  return [
    '-ss',
    _trimNumberFormat(startSeconds),
    '-t',
    _trimNumberFormat(duration),
  ];
}

// ---------------------------------------------------------------------------
// Watermark e GIF (grafici filter_complex/labeled)
// ---------------------------------------------------------------------------

/// Valore di margine in pixel usato per il posizionamento dei watermark.
const int _watermarkMargin = 10;

/// Espressione x/y dell'overlay FFmpeg per la posizione del watermark.
/// Usa solo variabili verificate su questo build (`main_w`, `main_h`,
/// `overlay_w`, `overlay_h`; `ow`/`oh` non sono supportate).
String _watermarkOverlayXY(WatermarkPosition position) {
  const m = _watermarkMargin;
  switch (position) {
    case WatermarkPosition.topLeft:
      return 'x=$m:y=$m';
    case WatermarkPosition.topRight:
      return 'x=main_w-overlay_w-$m:y=$m';
    case WatermarkPosition.bottomLeft:
      return 'x=$m:y=main_h-overlay_h-$m';
    case WatermarkPosition.bottomRight:
      return 'x=main_w-overlay_w-$m:y=main_h-overlay_h-$m';
    case WatermarkPosition.center:
      return 'x=(main_w-overlay_w)/2:y=(main_h-overlay_h)/2';
  }
}

/// Catena del watermark sorgente (senza label di output): `movie=<path>` più
/// eventuale scale relativo alla larghezza propria e opacità. Il percorso è
/// escapato secondo la sintassi filtergraph di FFmpeg.
String _watermarkSourceChain(WatermarkSettings watermark) {
  final path = watermark.sourcePath!;

  // Escape del percorso secondo la sintassi filtergraph di FFmpeg: i valori
  // tra apici singoli vanno protetti da apici e backslash interni.
  final escaped = path.replaceAll(r'\', r'\\').replaceAll("'", r"\'");
  var chain = "movie='$escaped'";

  if (watermark.scale > 0 && watermark.scale <= 10) {
    chain += ',scale=iw*${_trimNumberFormat(watermark.scale)}:-2';
  }
  chain += ',format=rgba';
  if (watermark.opacity < 0.99) {
    chain += ',colorchannelmixer=aa=${_trimNumberFormat(watermark.opacity)}';
  }
  return chain;
}

/// Costruisce il grafico labeled per applicare un watermark (immagine o
/// clip video) da solo, senza altri filtri video: da usare direttamente
/// come `-vf`. Restituisce una stringa vuota se le impostazioni non sono
/// valide.
String buildWatermarkFilterGraph(WatermarkSettings watermark) {
  if (!watermark.isValid || watermark.sourcePath == null) return '';

  final xy = _watermarkOverlayXY(watermark.position);
  return '${_watermarkSourceChain(watermark)}[wm];[0][wm]overlay=$xy';
}

/// Combina la catena filtri video esistente (vuota se assente) con il
/// watermark tramite `movie`/`overlay`, producendo un UNICO grafico `-vf`
/// valido (1 input e 1 output, come richiesto dai filtergraph semplici).
///
/// Quando c'è una catena base si usa `[0]<base>[b];...[b][wm]overlay=...`;
/// senza catena base il watermark è l'unico passaggio (`[0][wm]overlay`).
/// Se le impostazioni del watermark non sono valide la catena base viene
/// restituita invariata (degradazione gentile).
String buildWatermarkCombinedFilterGraph({
  required String baseFilterChain,
  required WatermarkSettings watermark,
}) {
  if (!watermark.isValid || watermark.sourcePath == null) {
    return baseFilterChain;
  }

  final xy = _watermarkOverlayXY(watermark.position);
  final source = '${_watermarkSourceChain(watermark)}[wm]';

  if (baseFilterChain.trim().isEmpty) {
    return '$source;[0][wm]overlay=$xy';
  }
  return '[0]$baseFilterChain[b];$source;[b][wm]overlay=$xy';
}

/// Costruisce il grafico per la creazione di una GIF animata a due passaggi
/// (palette) da un segmento del video: `fps` + `scale` + `split`, poi
/// `palettegen` e `paletteuse`. Da passare come `-vf` completo.
/// Restituisce una stringa vuota se le impostazioni non sono valide.
String buildGifFilterGraph(GifSettings gif) {
  if (!gif.isValid || gif.fps <= 0) return '';

  var chain = '[0:v]fps=${gif.fps}';
  if (gif.width > 0) {
    chain += ',scale=${gif.width}:-2:flags=lanczos';
  }
  chain += ',split[fg][c];';
  chain += '[c]palettegen=max_colors=128[p];';
  chain += '[fg][p]paletteuse=dither=bayer:bayer_scale=5';
  return chain;
}