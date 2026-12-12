import 'package:flutter_test/flutter_test.dart';
import 'package:video_converter_pro/models/frame_export.dart';
import 'package:video_converter_pro/models/watermark_settings.dart';
import 'package:video_converter_pro/services/ffmpeg_command_utils.dart' as cmd;

/// Test unitari del command builder FFmpeg (punto M4 dell'audit).
/// Verificano gli argomenti esatti prodotti da ogni caso, così che una
/// regressione nel mapping preset/retry policy sia visibile subito.
void main() {
  group('curvesFilter', () {
    test('mapping corretto per ogni preset noto', () {
      expect(cmd.curvesFilter('contrast'), 'curves=preset=strong_contrast');
      expect(cmd.curvesFilter('vivid'), 'curves=preset=increase_contrast');
      expect(cmd.curvesFilter('cinematic'), 'curves=preset=medium_contrast');
      expect(cmd.curvesFilter('lighter'), 'curves=preset=lighter');
      expect(cmd.curvesFilter('darker'), 'curves=preset=darker');
      expect(cmd.curvesFilter('vintage'), 'curves=preset=vintage');
      expect(cmd.curvesFilter('linear_contrast'), 'curves=preset=linear_contrast');
    });

    test('preset sconosciuto produce filtro vuoto', () {
      expect(cmd.curvesFilter('saturazione_estrema'), '');
      expect(cmd.curvesFilter(''), '');
    });
  });

  group('colorProfileFilter', () {
    test('mapping corretto per ogni profilo noto', () {
      expect(cmd.colorProfileFilter('vivid'), 'eq=saturation=1.3:contrast=1.1');
      expect(cmd.colorProfileFilter('cinematic'), 'eq=contrast=1.15:saturation=0.95:gamma=1.05');
      expect(cmd.colorProfileFilter('bw'), 'hue=s=0');
      expect(cmd.colorProfileFilter('sepia'),
          'colorchannelmixer=.393:.769:.189:0:.349:.686:.168:0:.272:.534:.131');
      expect(cmd.colorProfileFilter('cool'), 'colorbalance=rs=0.9:gs=1.0:bs=1.1');
      expect(cmd.colorProfileFilter('warm'), 'colorbalance=rs=1.1:gs=1.0:bs=0.9');
    });

    test('profilo sconosciuto produce filtro vuoto', () {
      expect(cmd.colorProfileFilter('matrix_x'), '');
      expect(cmd.colorProfileFilter(''), '');
    });
  });

  group('deinterlaceFilter / stabilizationFilter', () {
    test('deinterlace disattivato con GPU (hw decoder lo gestisce)', () {
      expect(cmd.deinterlaceFilter(true), '');
    });

    test('deinterlace yadif attivo su CPU', () {
      expect(cmd.deinterlaceFilter(false), 'yadif=0:-1:0');
    });

    test('stabilization filtro desshake esatto', () {
      expect(cmd.stabilizationFilter, 'deshake=rx=16:ry=16');
    });
  });

  group('simplifyFilterChain', () {
    test('catena vuota resta vuota', () {
      expect(cmd.simplifyFilterChain(''), '');
    });

    test('filtro singolo invariato', () {
      expect(cmd.simplifyFilterChain('scale=720:-2'), 'scale=720:-2');
    });

    test('segmenti vuoti e spazi vengono ripuliti', () {
      expect(cmd.simplifyFilterChain(' scale=480:-2 , '), 'scale=480:-2');
    });

    test('rimuove nlmeans (troppo pesante)', () {
      expect(cmd.simplifyFilterChain('eq=saturation=1.1,nlmeans=sigma=2,scale=720:-2'),
          'eq=saturation=1.1,scale=720:-2');
    });

    test('con tonemap presente, il filtro zscale viene rimosso', () {
      // Nota: solo i filtri che contengono "zscale" vengono saltati quando
      // la catena contiene anche "tonemap"; un tonemap isolato resta.
      expect(cmd.simplifyFilterChain('zscale=t=linear,zformat=nv12,tonemap=hable'),
          'zformat=nv12,tonemap=hable');
    });

    test('limite di 5 filtri: i successivi vengono scartati', () {
      expect(
        cmd.simplifyFilterChain('eq=a,b=c,d,e,f,g,h'),
        'eq=a,b=c,d,e,f',
      );
    });
  });

  group('combineFilterStages', () {
    test('unisce più stage in un\'unica catena', () {
      expect(cmd.combineFilterStages([
        ['scale=720:-2'],
        ['yadif=0:-1:0', 'eq=saturation=1.2'],
      ]), 'scale=720:-2,yadif=0:-1:0,eq=saturation=1.2');
    });

    test('nessuno stage produce stringa vuota', () {
      expect(cmd.combineFilterStages([]), '');
      expect(cmd.combineFilterStages([const <String>[], const []]), '');
    });
  });

  group('safeHardwareRetryCommand', () {
    test('rimuove le flag hardware e il loro valore', () {
      final original = [
        '-i', 'input.mp4',
        '-c:v', 'h264_nvenc',
        '-preset', 'p7',
        '-rc', 'vbr',
        '-b_ref_mode', 'middle',
        '-g', '250',
      ];
      expect(cmd.safeHardwareRetryCommand(original), [
        '-i', 'input.mp4',
        '-c:v', 'h264_nvenc',
        '-g', '250',
      ]);
    });

    test('non tocca i flag fuori dalla black list', () {
      final original = ['-fflags', '+genpts', '-movflags', '+faststart'];
      expect(cmd.safeHardwareRetryCommand(original), original);
    });

    test('flag di black list alla fine senza valore non corrompe la lista', () {
      final original = ['-c:v', 'h264_nvenc', '-zerolatency'];
      expect(cmd.safeHardwareRetryCommand(original), ['-c:v', 'h264_nvenc']);
    });

    test('la lista originale non viene mutata', () {
      final original = <String>['-preset', 'fast', '-i', 'in.mp4'];
      cmd.safeHardwareRetryCommand(original);
      expect(original, ['-preset', 'fast', '-i', 'in.mp4']);
    });

    test('lista vuota resta vuota', () {
      expect(cmd.safeHardwareRetryCommand([]), isEmpty);
    });
  });

  group('minimalGpuRetryCommand', () {
    test('nvenc: normalizza il codec a h264_nvenc e ripulisce le opzioni', () {
      final original = ['-c:v', 'h264_nvenc_hevc', '-preset', 'p7', '-rc', 'vbr'];
      expect(cmd.minimalGpuRetryCommand(original), ['-c:v', 'h264_nvenc']);
    });

    test('qsv: normalizza il codec a h264_qsv', () {
      final original = ['-c:v', 'h264_qsv_10le', '-global_quality', '23'];
      expect(cmd.minimalGpuRetryCommand(original), ['-c:v', 'h264_qsv']);
    });

    test('amf: normalizza il codec a h264_amf', () {
      final original = ['-c:v', 'h264_amf', '-quality', 'high'];
      expect(cmd.minimalGpuRetryCommand(original), ['-c:v', 'h264_amf']);
    });

    test('vaapi: normalizza il codec a h264_vaapi', () {
      final original = ['-c:v', 'h264_vaapi_hw', '-low_power', '1'];
      expect(cmd.minimalGpuRetryCommand(original), ['-c:v', 'h264_vaapi']);
    });

    test('codec hardware non mappato: solo pulizia opzioni, codec invariato', () {
      final original = ['-c:v', 'h264_vulkan', '-preset', 'fast'];
      expect(cmd.minimalGpuRetryCommand(original), ['-c:v', 'h264_vulkan']);
    });

    test('senza -c:v la lista resta invariata (dopo pulizia)', () {
      final original = ['-i', 'in.mp4', '-preset', 'medium'];
      expect(cmd.minimalGpuRetryCommand(original), ['-i', 'in.mp4']);
    });

    test('-c:v come ultimo token senza valore non corrompe la lista', () {
      final original = ['-i', 'in.mp4', '-c:v'];
      expect(cmd.minimalGpuRetryCommand(original), ['-i', 'in.mp4', '-c:v']);
    });
  });

  group('cpuFallbackRetryCommand', () {
    test('sostituisce il codec hardware con libx264 e ripulisce le opzioni', () {
      final original = [
        '-i', 'input.mp4',
        '-c:v', 'h264_nvenc',
        '-preset', 'p7',
        '-rc', 'vbr_hq',
      ];
      expect(cmd.cpuFallbackRetryCommand(original), [
        '-i', 'input.mp4',
        '-c:v', 'libx264',
      ]);
    });

    test('senza codec hardware: solo pulizia opzioni GPU', () {
      final original = ['-c:v', 'h264_nvenc', '-zerolatency', '1'];
      expect(cmd.cpuFallbackRetryCommand(original), [
        '-c:v', 'libx264',
      ]);
    });

    test('la lista originale non viene mutata', () {
      final original = <String>['-c:v', 'h264_nvenc'];
      cmd.cpuFallbackRetryCommand(original);
      expect(original, ['-c:v', 'h264_nvenc']);
    });
  });

  group('preset encoder per backend GPU', () {
    test('NVENC: p1/p4/p6/p7 con default p4', () {
      expect(cmd.nvencPreset('fast'), 'p1');
      expect(cmd.nvencPreset('medium'), 'p4');
      expect(cmd.nvencPreset('slow'), 'p6');
      expect(cmd.nvencPreset('high_quality'), 'p7');
      expect(cmd.nvencPreset('qualunque'), 'p4');
    });

    test('QSV: veryfast/medium/slow/veryslow con default medium', () {
      expect(cmd.qsvPreset('fast'), 'veryfast');
      expect(cmd.qsvPreset('medium'), 'medium');
      expect(cmd.qsvPreset('slow'), 'slow');
      expect(cmd.qsvPreset('high_quality'), 'veryslow');
      expect(cmd.qsvPreset('qualunque'), 'medium');
    });

    test('AMF: speed/balanced/quality con default balanced', () {
      expect(cmd.amfPreset('fast'), 'speed');
      expect(cmd.amfPreset('medium'), 'balanced');
      expect(cmd.amfPreset('slow'), 'quality');
      expect(cmd.amfPreset('high_quality'), 'quality');
      expect(cmd.amfPreset('qualunque'), 'balanced');
    });

    test('VAAPI: 1/4/6/8 con default 4', () {
      expect(cmd.vaapiPreset('fast'), '1');
      expect(cmd.vaapiPreset('medium'), '4');
      expect(cmd.vaapiPreset('slow'), '6');
      expect(cmd.vaapiPreset('high_quality'), '8');
      expect(cmd.vaapiPreset('qualunque'), '4');
    });
  });

  group('optimalPixelFormat', () {
    test('codec software: preserva il formato originale (null)', () {
      expect(cmd.optimalPixelFormat('libx264', false), isNull);
      expect(cmd.optimalPixelFormat('h264_nvenc', false), isNull);
    });

    test('backend hardware supportati: nv12', () {
      expect(cmd.optimalPixelFormat('h264_nvenc', true), 'nv12');
      expect(cmd.optimalPixelFormat('h264_qsv', true), 'nv12');
      expect(cmd.optimalPixelFormat('h264_amf', true), 'nv12');
      expect(cmd.optimalPixelFormat('h264_vaapi', true), 'nv12');
    });

    test('VideoToolbox e codec ignoti: preserva il formato originale (null)', () {
      expect(cmd.optimalPixelFormat('h264_videotoolbox', true), isNull);
      expect(cmd.optimalPixelFormat('h264_vulkan', true), isNull);
    });
  });

  group('safeThreadCount', () {
    test('0 = automatico: tutti i processor su CPU', () {
      expect(
        cmd.safeThreadCount(requestedThreads: 0, usingGpu: false, processorCount: 8),
        8,
      );
    });

    test('0 = automatico: metà dei processor suggeriti su GPU (con clamp)', () {
      expect(
        cmd.safeThreadCount(requestedThreads: 0, usingGpu: true, processorCount: 8),
        4,
      );
      // clamp inferiore a 2
      expect(
        cmd.safeThreadCount(requestedThreads: 0, usingGpu: true, processorCount: 1),
        2,
      );
      // clamp superiore a 16
      expect(
        cmd.safeThreadCount(requestedThreads: 0, usingGpu: true, processorCount: 64),
        16,
      );
    });

    test('richiesta sotto il max viene rispettata', () {
      expect(
        cmd.safeThreadCount(requestedThreads: 3, usingGpu: false, processorCount: 8),
        3,
      );
    });

    test('richiesta sopra il max viene ridotta', () {
      expect(
        cmd.safeThreadCount(requestedThreads: 100, usingGpu: false, processorCount: 8),
        8,
      );
      expect(
        cmd.safeThreadCount(requestedThreads: 100, usingGpu: true, processorCount: 8),
        4,
      );
    });

    test('richiesta negativa clamped a 1', () {
      expect(
        cmd.safeThreadCount(requestedThreads: -5, usingGpu: false, processorCount: 8),
        1,
      );
    });

    test('clamp piattaforma: max 256 logical processor', () {
      // 512 -> clamp a 256
      expect(
        cmd.safeThreadCount(requestedThreads: 0, usingGpu: false, processorCount: 512),
        256,
      );
    });
  });

  group('parseTimecode', () {
    test('valore semplice in secondi', () {
      expect(cmd.parseTimecode('12.5'), 12.5);
      expect(cmd.parseTimecode('90'), 90.0);
    });

    test('MM:SS', () {
      expect(cmd.parseTimecode('01:30'), 90.0);
      expect(cmd.parseTimecode('00:45.5'), 45.5);
    });

    test('HH:MM:SS(.mmm)', () {
      expect(cmd.parseTimecode('00:01:30'), 90.0);
      expect(cmd.parseTimecode('01:02:03'), 3723.0);
      expect(cmd.parseTimecode('00:00:01.500'), 1.5);
    });

    test('valori non validi restituiscono null', () {
      expect(cmd.parseTimecode(''), isNull);
      expect(cmd.parseTimecode('   '), isNull);
      expect(cmd.parseTimecode('abc'), isNull);
      expect(cmd.parseTimecode('1:2:3:4'), isNull);
      expect(cmd.parseTimecode('-5'), isNull);
      expect(cmd.parseTimecode('01:-30'), isNull);
    });
  });

  group('formatTimecode', () {
    test('formatta HH:MM:SS', () {
      expect(cmd.formatTimecode(0), '00:00:00');
      expect(cmd.formatTimecode(65), '00:01:05');
      expect(cmd.formatTimecode(3723), '01:02:03');
    });

    test('valori negativi clamped a zero', () {
      expect(cmd.formatTimecode(-10), '00:00:00');
    });
  });

  group('buildTrimInputOptions', () {
    test('inizio positivo produce -ss e -t', () {
      expect(
        cmd.buildTrimInputOptions(startSeconds: 10, endSeconds: 25),
        ['-ss', '10', '-t', '15'],
      );
    });

    test('senza inizio produce solo -t', () {
      expect(
        cmd.buildTrimInputOptions(startSeconds: 0, endSeconds: 8.5),
        ['-t', '8.5'],
      );
    });

    test('decimali ripuliti dagli zeri finali', () {
      expect(
        cmd.buildTrimInputOptions(startSeconds: 1.25, endSeconds: 6.5),
        ['-ss', '1.25', '-t', '5.25'],
      );
    });

    test('segmento non valido produce lista vuota', () {
      expect(cmd.buildTrimInputOptions(startSeconds: 20, endSeconds: 20), isEmpty);
      expect(cmd.buildTrimInputOptions(startSeconds: 20, endSeconds: 10), isEmpty);
      expect(cmd.buildTrimInputOptions(startSeconds: -1, endSeconds: 5), isEmpty);
    });
  });

  group('buildWatermarkFilterGraph', () {
    WatermarkSettings wm({
      bool enabled = true,
      String? path = '/tmp/watermark.png',
      WatermarkPosition position = WatermarkPosition.bottomRight,
      double opacity = 1.0,
      double scale = 0.25,
    }) {
      return WatermarkSettings(
        enabled: enabled,
        sourcePath: path,
        position: position,
        opacity: opacity,
        scale: scale,
      );
    }

    test('disabilitato produce stringa vuota', () {
      expect(cmd.buildWatermarkFilterGraph(wm(enabled: false)), '');
    });

    test('path mancante produce stringa vuota', () {
      expect(cmd.buildWatermarkFilterGraph(wm(path: null)), '');
    });

    test('base: movie + overlay senza opacity (1.0)', () {
      expect(
        cmd.buildWatermarkFilterGraph(wm()),
        "movie='/tmp/watermark.png',scale=iw*0.25:-2,format=rgba[wm];"
        '[0][wm]overlay=x=main_w-overlay_w-10:y=main_h-overlay_h-10',
      );
    });

    test('opacity sotto 1 aggiunge colorchannelmixer', () {
      final graph = cmd.buildWatermarkFilterGraph(wm(opacity: 0.6, scale: 0.3));
      expect(graph, contains('colorchannelmixer=aa=0.6'));
      expect(graph, startsWith("movie='/tmp/watermark.png',scale=iw*0.3:-2,format=rgba,"));
    });

    test('scale <= 0 o > 10 non applica lo scale', () {
      expect(cmd.buildWatermarkFilterGraph(wm(scale: 0)), contains('movie='));
      expect(cmd.buildWatermarkFilterGraph(wm(scale: 0)), isNot(contains('scale=')));
      expect(cmd.buildWatermarkFilterGraph(wm(scale: 50)), isNot(contains('scale=')));
    });

    test('tutte le posizioni producono espressioni x/y valide', () {
      expect(cmd.buildWatermarkFilterGraph(wm(position: WatermarkPosition.topLeft)),
          endsWith('overlay=x=10:y=10'));
      expect(cmd.buildWatermarkFilterGraph(wm(position: WatermarkPosition.topRight)),
          endsWith('overlay=x=main_w-overlay_w-10:y=10'));
      expect(cmd.buildWatermarkFilterGraph(wm(position: WatermarkPosition.bottomLeft)),
          endsWith('overlay=x=10:y=main_h-overlay_h-10'));
      expect(cmd.buildWatermarkFilterGraph(wm(position: WatermarkPosition.center)),
          endsWith('overlay=x=(main_w-overlay_w)/2:y=(main_h-overlay_h)/2'));
    });

    test('path con apici e virgolette vengono escapati', () {
      final graph = cmd.buildWatermarkFilterGraph(wm(path: "/tmp/o'bracket.png"));
      expect(graph, contains(r"movie='/tmp/o\'bracket.png'"));
    });
  });

  group('buildWatermarkCombinedFilterGraph', () {
    WatermarkSettings wm({
      String? path = '/tmp/watermark.png',
      WatermarkPosition position = WatermarkPosition.bottomRight,
      double opacity = 1.0,
      double scale = 0.25,
    }) {
      return WatermarkSettings(
        enabled: true,
        sourcePath: path,
        position: position,
        opacity: opacity,
        scale: scale,
      );
    }

    test('senza catena base equivale a buildWatermarkFilterGraph', () {
      expect(
        cmd.buildWatermarkCombinedFilterGraph(
          baseFilterChain: '',
          watermark: wm(),
        ),
        cmd.buildWatermarkFilterGraph(wm()),
      );
    });

    test('con catena base usa [0]...[b] e overlay su [b]', () {
      final graph = cmd.buildWatermarkCombinedFilterGraph(
        baseFilterChain: 'scale=640:-2',
        watermark: wm(position: WatermarkPosition.topLeft),
      );
      expect(
        graph,
        '[0]scale=640:-2[b];'
        "movie='/tmp/watermark.png',scale=iw*0.25:-2,format=rgba[wm];"
        '[b][wm]overlay=x=10:y=10',
      );
    });

    test('watermark non valido restituisce la catena base invariata', () {
      final graph = cmd.buildWatermarkCombinedFilterGraph(
        baseFilterChain: 'scale=640:-2',
        watermark: wm(path: null),
      );
      expect(graph, 'scale=640:-2');
    });
  });

  group('buildGifFilterGraph', () {
    GifSettings gif({
      bool valid = true,
      double start = 0,
      double end = 5,
      int fps = 12,
      int width = 480,
    }) {
      return GifSettings(
        startSeconds: valid ? start : 5,
        endSeconds: valid ? end : 0,
        fps: fps,
        width: width,
      );
    }

    test('catena due passaggio completa con palette', () {
      expect(
        cmd.buildGifFilterGraph(gif()),
        '[0:v]fps=12,scale=480:-2:flags=lanczos,split[fg][c];'
        '[c]palettegen=max_colors=128[p];'
        '[fg][p]paletteuse=dither=bayer:bayer_scale=5',
      );
    });

    test('width <= 0 omette lo scale', () {
      final graph = cmd.buildGifFilterGraph(gif(width: 0));
      expect(
        graph,
        '[0:v]fps=12,split[fg][c];'
        '[c]palettegen=max_colors=128[p];'
        '[fg][p]paletteuse=dither=bayer:bayer_scale=5',
      );
    });

    test('range non valido o fps <= 0 producono stringa vuota', () {
      expect(cmd.buildGifFilterGraph(gif(valid: false)), '');
      expect(cmd.buildGifFilterGraph(gif(fps: 0)), '');
    });
  });
}
