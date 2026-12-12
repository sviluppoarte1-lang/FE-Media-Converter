/// Denominazione automatica dei file di output basata su pattern.
///
/// Token riconosciuti nel pattern:
/// - `{name}`  → nome del file sorgente senza estensione
/// - `{ext}`   → estensione target (senza punto)
/// - `{date}`  → data corrente in formato yyyy-MM-dd
/// - `{time}`  → ora corrente in formato HH-mm-ss
class OutputNamer {
  /// Applica [pattern] sostituendo i token con i valori effettivi e
  /// sanificando i caratteri non validi nei nomi di file.
  static String applyPattern(
    String pattern, {
    required String name,
    required String ext,
    DateTime? now,
  }) {
    final dt = now ?? DateTime.now();
    final twoDigits = (int n) => n.toString().padLeft(2, '0');

    var result = pattern;
    result = result.replaceAll('{name}', name);
    result = result.replaceAll('{ext}', ext);
    result = result.replaceAll(
      '{date}',
      '${dt.year}-${twoDigits(dt.month)}-${twoDigits(dt.day)}',
    );
    result = result.replaceAll(
      '{time}',
      '${twoDigits(dt.hour)}-${twoDigits(dt.minute)}-${twoDigits(dt.second)}',
    );

    // Sanificazione: rimuove separatori di percorso e caratteri illegali
    // nei nomi di file Linux/Windows, collassa spazi multipli.
    result = result.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
    result = result.replaceAll(RegExp(r'\s+'), ' ').trim();

    return result.isEmpty ? 'output' : result;
  }

  /// Costruisce il nome base (senza estensione) per un file di output.
  static String buildOutputBaseName({
    required String pattern,
    required String inputPath,
  }) {
    final name = inputPath.split('/').last.replaceAll(RegExp(r'\.[^.]+$'), '');
    return applyPattern(pattern, name: name, ext: '');
  }

  /// Nome file completo `<base>.<ext>` derivato dal pattern.
  static String buildOutputFileName({
    required String pattern,
    required String inputPath,
    required String targetExtension,
  }) {
    final name = inputPath.split('/').last.replaceAll(RegExp(r'\.[^.]+$'), '');
    return '${applyPattern(pattern, name: name, ext: targetExtension)}.$targetExtension';
  }
}
