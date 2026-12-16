import 'dart:async';
import 'dart:io';
import 'package:flutter/services.dart';

/// Listener degli eventi "file aperti dall'estero" (es. "Apri con → FE Media
/// Converter" da Dolphin/Plasma quando l'app è già in esecuzione).
///
/// Il lato nativo (linux/my_application.cc) è registrato come single-instance
/// con G_APPLICATION_HANDLES_OPEN: quando un secondo processo viene avviato
/// con file come argv, GApplication inoltra i percorsi all'istanza attiva via
/// DBus e il canale nativo invia l'evento push "onFilesOpened" su questo
/// method channel. Qui lo raccogliamo e lo esponiamo come stream.
class OpenFileListener {
  OpenFileListener._();

  static final OpenFileListener instance = OpenFileListener._();

  static const MethodChannel _channel = MethodChannel('com.videoconverterpro/args');

  final StreamController<List<String>> _filesStream =
      StreamController<List<String>>.broadcast();

  /// Stream dei percorsi di file ricevuti mentre l'app era già in esecuzione.
  Stream<List<String>> get filesStream => _filesStream.stream;

  bool _initialized = false;

  /// Registra il handler nativo una sola volta (da chiamare nel main, prima
  /// di runApp) e chiede subito i file pendenti via "getPendingFiles" per non
  /// perdere quelli arrivati durante l'avvio.
  void setup() {
    if (_initialized) return;
    _initialized = true;

    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onFilesOpened') {
        final args = call.arguments;
        if (args is List) {
          final files = normalizePaths(args.whereType<String>().toList());
          if (files.isNotEmpty) {
            _filesStream.add(files);
          }
        }
      }
    });

    // Recupera eventuali file già pendenti (race all'avvio).
    unawaited(_queryPending());
  }

  Future<void> _queryPending() async {
    try {
      final result = await _channel.invokeMethod<List<dynamic>>('getPendingFiles');
      if (result != null && result.isNotEmpty) {
        final files = normalizePaths(result.whereType<String>().toList());
        if (files.isNotEmpty) {
          _filesStream.add(files);
        }
      }
    } on PlatformException {
      // Canale non ancora pronto: nessun problema, l'evento push coprirà.
    } catch (_) {}
  }

  void dispose() {
    _filesStream.close();
  }

  /// Normalizza una lista di argomenti grezzi (argv o URI "file://...") in
  /// percorsi assoluti esistenti; scarta gli elementi non validi.
  static List<String> normalizePaths(List<String> rawArgs) {
    final result = <String>[];
    for (final arg in rawArgs) {
      String filePath = arg.trim();

      if (filePath.startsWith('file://')) {
        filePath = Uri.decodeComponent(filePath.substring(7));
      }

      if (!filePath.startsWith('/')) {
        filePath = '${Directory.current.path}/$filePath';
      }

      if (filePath.endsWith('/') && filePath.length > 1) {
        filePath = filePath.substring(0, filePath.length - 1);
      }

      if (File(filePath).existsSync() && !result.contains(filePath)) {
        result.add(filePath);
      }
    }
    return result;
  }
}