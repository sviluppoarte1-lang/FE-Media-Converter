import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:file_picker/file_picker.dart';

import 'package:video_converter_pro/l10n/app_localizations.dart';
import 'package:video_converter_pro/utils/ffmpeg_paths.dart';
import 'package:video_converter_pro/utils/snap_environment.dart';

/// Editor video semplice (non professionale): riproduzione, preview e
/// segmenti con taglia/copia/incolla. Si appoggia ai binari ffmpeg già
/// bundlati, senza aggiungere dipendenze native.
class VideoEditorPanel extends StatefulWidget {
  final String? initialClipPath;
  /// Callback verso il provider di stato: aggiunge file alla selezione
  /// principale dell'app (scheda Conversione).
  final void Function(List<String> paths) onClipsAddedToSelection;

  /// Callback verso home_screen: sostituisce la clip sorgente con il segmento
  /// appena tagliato nella selezione file (scheda Conversione).
  final void Function(String oldPath, String newPath)? onClipReplacedInSelection;

  const VideoEditorPanel({
    super.key,
    this.initialClipPath,
    required this.onClipsAddedToSelection,
    this.onClipReplacedInSelection,
  });

  @override
  State<VideoEditorPanel> createState() => _VideoEditorPanelState();
}

class _VideoEditorPanelState extends State<VideoEditorPanel>
    with AutomaticKeepAliveClientMixin {
  String? _clipPath;
  Duration _duration = Duration.zero;
  Duration _position = Duration.zero;
  int _videoWidth = 16;
  int _videoHeight = 9;
  bool _loadingClip = false;

  // Segmento marcato (in/out). Se non marcati, si usa l'intera clip.
  Duration? _inPoint;
  Duration? _outPoint;

  // Preview immagine estratta con ffmpeg alla posizione corrente.
  String? _previewPath;
  bool _extractingPreview = false;
  Timer? _previewDebounce;
  int _previewRequest = 0;

  // Player esterno ffplay (finestra separata).
  Process? _playerProcess;
  Timer? _positionTimer;
  bool _isPlaying = false;
  DateTime? _playStartWallClock;

  final List<String> _clipboard = [];
  bool _busy = false;

  // Undo: snapshot dello stato dell'editor prima di ogni azione che lo
  // modifica (marcatori, taglio, incolla), così l'utente può tornare indietro.
  static const int _maxUndoStack = 30;
  final List<_EditorSnapshot> _undoStack = [];

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    if (widget.initialClipPath != null) {
      _loadClip(widget.initialClipPath!);
    }
  }

  @override
  void didUpdateWidget(covariant VideoEditorPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Se la selezione principale cambia file, sincronizza l'editor.
    final newClip = widget.initialClipPath;
    if (newClip != null && newClip != _clipPath) {
      _loadClip(newClip);
    }
  }

  @override
  void dispose() {
    _previewDebounce?.cancel();
    _positionTimer?.cancel();
    try {
      _playerProcess?.kill();
    } catch (_) {}
    super.dispose();
  }

  // ----------------------------------------------------------------Clip---

  Future<void> _pickClip() async {
    final l10n = AppLocalizations.of(context)!;
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.video,
        allowMultiple: false,
        withData: false,
      );
      if (result == null || result.files.isEmpty) return;
      final path = result.files.first.path;
      if (path == null) return;
      _loadClip(path);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(l10n.error)),
        );
      }
    }
  }

  Future<void> _loadClip(String path) async {
    final file = File(path);
    if (!await file.exists()) return;

    // Ferma la riproduzione della clip precedente.
    _stopPlayback();
    _previewDebounce?.cancel();

    setState(() {
      _clipPath = path;
      _loadingClip = true;
      _duration = Duration.zero;
      _position = Duration.zero;
      _inPoint = null;
      _outPoint = null;
      _videoWidth = 16;
      _videoHeight = 9;
    });

    await _probe(path);
    if (!mounted) return;
    setState(() {
      _loadingClip = false;
    });
    await _refreshPreview();
  }

  Future<void> _probe(String path) async {
    try {
      final process = await Process.run(FFmpegPaths.ffprobePath, [
        '-v', 'error',
        '-select_streams', 'v:0',
        '-show_entries', 'stream=width,height',
        '-of', 'json',
        path,
      ]);
      if (process.exitCode == 0) {
        final out = process.stdout.toString();
        final widthMatch = RegExp(r'"width":\s*(\d+)').firstMatch(out);
        final heightMatch = RegExp(r'"height":\s*(\d+)').firstMatch(out);
        if (mounted && widthMatch != null) {
          setState(() {
            _videoWidth = int.tryParse(widthMatch.group(1) ?? '') ?? 16;
            _videoHeight = int.tryParse(heightMatch?.group(1) ?? '') ?? 9;
          });
        }
      }

      final durationProcess = await Process.run(FFmpegPaths.ffprobePath, [
        '-v', 'error',
        '-show_entries', 'format=duration',
        '-of', 'default=noprint_wrappers=1:nokey=1',
        path,
      ]);
      if (durationProcess.exitCode == 0 && mounted) {
        final seconds =
            double.tryParse(durationProcess.stdout.toString().trim());
        if (seconds != null && seconds.isFinite) {
          setState(() {
            _duration = Duration(milliseconds: (seconds * 1000).toInt());
          });
        }
      }
    } catch (_) {
      // Ignora errori di probing
    }
  }

  // --------------------------------------------------------------Preview---

  Future<void> _refreshPreview({bool immediate = false}) async {
    if (_clipPath == null) return;
    _previewDebounce?.cancel();
    if (immediate) {
      await _extractFrame();
      return;
    }
    _previewDebounce = Timer(const Duration(milliseconds: 300), () async {
      if (!mounted) return;
      await _extractFrame();
    });
  }

  Future<void> _extractFrame() async {
    final path = _clipPath;
    if (path == null || !mounted) return;
    final request = ++_previewRequest;
    setState(() {
      _extractingPreview = true;
    });

    try {
      final tempDir = Directory.systemTemp.createTempSync('vcedit_preview_');
      final outFile = File(p.join(tempDir.path, 'frame.png'));
      var positionSec = _position.inMilliseconds / 1000.0;
      if (positionSec < 0) positionSec = 0;

      await Process.run(FFmpegPaths.ffmpegPath, [
        '-y', '-loglevel', 'quiet',
        '-ss', positionSec.toStringAsFixed(2),
        '-i', path,
        '-frames:v', '1',
        '-vf', 'scale=480:-2',
        outFile.path,
      ]);

      if (!mounted) {
        try { tempDir.deleteSync(recursive: true); } catch (_) {}
        return;
      }
      if (request != _previewRequest) {
        // Richiesta più recente partita: scarta questa preview.
        try { tempDir.deleteSync(recursive: true); } catch (_) {}
        return;
      }

      setState(() {
        _extractingPreview = false;
        _previewPath = outFile.existsSync() ? outFile.path : null;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _extractingPreview = false;
        });
      }
    }
  }

  // -------------------------------------------------------------Playback---

  Future<void> _togglePlayback() async {
    if (_isPlaying) {
      _stopPlayback();
    } else {
      await _startPlayback();
    }
  }

  Future<void> _startPlayback() async {
    if (_clipPath == null || _duration <= Duration.zero) return;
    try {
      _playerProcess = await Process.start(FFmpegPaths.ffplayPath, [
        '-autoexit',
        '-loglevel', 'quiet',
        '-ss', (_position.inMilliseconds / 1000.0).toStringAsFixed(3),
        _clipPath!,
      ]);

      if (!mounted) {
        _stopPlayback();
        return;
      }

      final startOffset = _position;
      _playStartWallClock = DateTime.now();

      setState(() {
        _isPlaying = true;
      });

      // Consuma stdout/stderr per evitare errori di stream non gestiti.
      _playerProcess!.stdout.listen(
        (_) {},
        onError: (e) {
          // Ignora errori di stream
        },
        cancelOnError: false,
      );
      _playerProcess!.stderr.listen(
        (_) {},
        onError: (e) {
          // Ignora errori di stream
        },
        cancelOnError: false,
      );

      _positionTimer = Timer.periodic(const Duration(milliseconds: 100), (timer) {
        if (!mounted || !_isPlaying || _playerProcess == null) {
          timer.cancel();
          return;
        }
        final start = _playStartWallClock ?? DateTime.now();
        final elapsed = DateTime.now().difference(start);
        final next = startOffset + elapsed;
        setState(() {
          if (next >= _duration) {
            _position = _duration;
            _stopPlayback();
          } else {
            _position = next;
          }
        });
      });

      _playerProcess!.exitCode.then((_) {
        if (mounted && _isPlaying) {
          _stopPlayback();
        }
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _isPlaying = false;
        });
      }
    }
  }

  void _stopPlayback() {
    try {
      _playerProcess?.kill();
    } catch (_) {}
    _playerProcess = null;
    _positionTimer?.cancel();
    _positionTimer = null;
    if (_isPlaying) {
      setState(() {
        _isPlaying = false;
      });
    }
  }

  // ----------------------------------------------------------------Undo---

  void _pushUndo() {
    _undoStack.add(
      _EditorSnapshot(
        clipPath: _clipPath,
        position: _position,
        inPoint: _inPoint,
        outPoint: _outPoint,
        clipboard: List<String>.from(_clipboard),
      ),
    );
    if (_undoStack.length > _maxUndoStack) {
      _undoStack.removeAt(0);
    }
  }

  Future<void> _undo() async {
    if (_undoStack.isEmpty || _busy) return;
    final snapshot = _undoStack.removeLast();
    setState(() {
      _clipboard.clear();
      _clipboard.addAll(snapshot.clipboard);
    });

    // Se il taglie ha sostituito la clip sorgente, riporta anche la selezione
    // principale al file originale e ricarica quello nell'editor.
    if (snapshot.clipPath != null && snapshot.clipPath != _clipPath) {
      final current = _clipPath;
      if (current != null) {
        widget.onClipReplacedInSelection?.call(current, snapshot.clipPath!);
      }
      await _loadClip(snapshot.clipPath!);
    } else {
      setState(() {
        _position = snapshot.position;
        _inPoint = snapshot.inPoint;
        _outPoint = snapshot.outPoint;
      });
      _refreshPreview();
    }
  }

  // --------------------------------------------------------------Segment---

  Duration get _segmentStart => _inPoint ?? Duration.zero;
  Duration get _segmentEnd =>
      _outPoint != null && _outPoint! > _segmentStart
          ? _outPoint!
          : _duration;

  bool get _segmentValid => _segmentEnd > _segmentStart;

  Future<String?> _exportSegment({required String destinationPath}) async {
    if (_clipPath == null || !_segmentValid) return null;
    final output = File(destinationPath);
    final startSec = (_segmentStart.inMilliseconds / 1000.0).toStringAsFixed(3);
    final durSec = ((_segmentEnd - _segmentStart).inMilliseconds / 1000.0)
        .toStringAsFixed(3);

    // Prova prima stream copy (veloce e lossless), poi ri-encode in fallback.
    // Nota: dopo il seek con -ss i timestamp si resettano, quindi si usa
    // -t (durata) invece di -to (timestamp assoluto di fine).
    final copy = await Process.run(FFmpegPaths.ffmpegPath, [
      '-y', '-loglevel', 'error',
      '-ss', startSec, '-i', _clipPath!,
      '-t', durSec,
      '-c', 'copy',
      output.path,
    ]);
    if (copy.exitCode == 0 && await output.exists()) {
      return output.path;
    }

    final reencode = await Process.run(FFmpegPaths.ffmpegPath, [
      '-y', '-loglevel', 'error',
      '-ss', startSec, '-i', _clipPath!,
      '-t', durSec,
      '-c:v', 'libx264', '-crf', '18', '-preset', 'medium',
      '-c:a', 'aac', '-b:a', '192k',
      output.path,
    ]);
    if (reencode.exitCode == 0 && await output.exists()) {
      return output.path;
    }
    return null;
  }

  String _generateSegmentPath(String baseDir) {
    final stem = p.basenameWithoutExtension(_clipPath!);
    final e = p.extension(_clipPath!);
    final ext = e.isEmpty ? '.mp4' : e;
    var candidate = File(p.join(baseDir, '${stem}_segment$ext'));
    var i = 1;
    while (candidate.existsSync()) {
      candidate = File(p.join(baseDir, '${stem}_segment_$i$ext'));
      i++;
    }
    return candidate.path;
  }

  String _getClipboardDir() {
    final dir = Directory(
      p.join(SnapEnvironment.homeDirectory, '.video-converter-pro', 'editor_clipboard'),
    );
    if (!dir.existsSync()) {
      dir.createSync(recursive: true);
    }
    return dir.path;
  }

  Future<void> _cutSegment() async {
    final l10n = AppLocalizations.of(context)!;
    if (_clipPath == null || !_segmentValid) return;
    _pushUndo();
    setState(() => _busy = true);
    try {
      final baseDir = p.dirname(_clipPath!);
      // In snap la scrivibilità fuori da $HOME è limitata: se la cartella
      // sorgente non è dentro $HOME, salva in $HOME invece.
      var targetDir = baseDir;
      final home = SnapEnvironment.homeDirectory;
      if (SnapEnvironment.isRunningInSnap && !baseDir.startsWith(home)) {
        targetDir = home;
      }

      final resultPath = await _exportSegment(
        destinationPath: _generateSegmentPath(targetDir),
      );

      if (!mounted) return;
      if (resultPath != null) {
        // Il segmento sostituisce la clip sorgente nella selezione file e
        // diventa anche la clip attiva nell'editor.
        widget.onClipReplacedInSelection?.call(_clipPath!, resultPath);
        _loadClip(resultPath);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(l10n.segmentCutDone)),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(l10n.error), backgroundColor: Colors.red),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _copySegment() async {
    final l10n = AppLocalizations.of(context)!;
    if (_clipPath == null || !_segmentValid) return;
    setState(() => _busy = true);
    try {
      final dir = _getClipboardDir();
      final resultPath = await _exportSegment(
        destinationPath: _generateSegmentPath(dir),
      );

      if (!mounted) return;
      if (resultPath != null) {
        _clipboard.add(resultPath);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(l10n.segmentCopied)),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(l10n.error), backgroundColor: Colors.red),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pasteClips() async {
    final l10n = AppLocalizations.of(context)!;
    if (_clipboard.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(l10n.nothingToPaste)),
      );
      return;
    }
    _pushUndo();

    final pasted = List<String>.from(_clipboard);
    _clipboard.clear();

    // Rinomina con suffisso "-paste" per evitare collisioni di nome in coda.
    final renamed = <String>[];
    for (final path in pasted) {
      final file = File(path);
      if (!file.existsSync()) continue;
      var candidate = p.join(
        p.dirname(path),
        '${p.basenameWithoutExtension(path)}_paste${p.extension(path)}',
      );
      var i = 1;
      while (File(candidate).existsSync()) {
        candidate = p.join(
          p.dirname(path),
          '${p.basenameWithoutExtension(path)}_paste_$i${p.extension(path)}',
        );
        i++;
      }
      try {
        await file.rename(candidate);
        renamed.add(candidate);
      } catch (_) {
        renamed.add(path);
      }
    }

    if (mounted && renamed.isNotEmpty) {
      widget.onClipsAddedToSelection(renamed);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(l10n.clipsPasted(renamed.length))),
      );
    }
  }

  // -------------------------------------------------------------------UI---

  String _formatTime(Duration d) {
    final h = d.inHours;
    final m = (d.inMinutes % 60).toString().padLeft(2, '0');
    final s = (d.inSeconds % 60).toString().padLeft(2, '0');
    if (h > 0) return '$h:$m:$s';
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final l10n = AppLocalizations.of(context)!;

    // Layout adattivo: usa tutta la larghezza disponibile, limita l'altezza
    // del preview alla porzione rimasta così i comandi restano visibili
    // sia in finestra che a tutto schermo.
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: LayoutBuilder(
          builder: (context, constraints) {
            const headerHeight = 84.0; // titolo + clip row
            const controlsHeight = 96.0; // player + segmento
            // Altezza disponibile per il preview dopo gli elementi fissi.
            final maxHeightForPreview =
                constraints.maxHeight - headerHeight - controlsHeight - 24;

            return SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    l10n.videoEditorTitle,
                    style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 12),

                  // Clip corrente / scelta file
                  Row(
                    children: [
                      const Icon(Icons.movie_outlined),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _clipPath ?? l10n.editorNoClip,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: Colors.grey.shade600),
                        ),
                      ),
                      const SizedBox(width: 8),
                      OutlinedButton.icon(
                        onPressed: _busy ? null : _pickClip,
                        icon: const Icon(Icons.folder_open, size: 18),
                        label: Text(l10n.selectVideoClip),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),

                  if (_loadingClip)
                    const Padding(
                      padding: EdgeInsets.all(24.0),
                      child: Center(child: CircularProgressIndicator()),
                    )
                  else if (_clipPath == null)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 32.0),
                      child: Column(
                        children: [
                          Icon(Icons.video_library_outlined,
                              size: 56, color: Colors.grey.shade400),
                          const SizedBox(height: 12),
                          Text(l10n.editorNoClip, textAlign: TextAlign.center),
                          const SizedBox(height: 8),
                          ElevatedButton.icon(
                            onPressed: _pickClip,
                            icon: const Icon(Icons.folder_open),
                            label: Text(l10n.selectVideoClip),
                          ),
                        ],
                      ),
                    )
                  else ...[
                    // Preview proporzionale alla clip ma mai oltre lo spazio
                    // disponibile (il padding sotto è di 8px).
                    Container(
                      constraints: BoxConstraints(maxHeight: maxHeightForPreview.clamp(120.0, 560.0)),
                      alignment: Alignment.center,
                      child: _buildPreview(context),
                    ),
                    const SizedBox(height: 8),
                    _buildPlayerControls(context),
                    const SizedBox(height: 4),
                    _buildSegmentControls(context),
                  ],
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildPreview(BuildContext context) {
    final container = Container(
      decoration: BoxDecoration(
        color: Colors.black87,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Stack(
        alignment: Alignment.center,
        children: [
          if (_previewPath != null)
            Image.file(File(_previewPath!), fit: BoxFit.contain)
          else if (!_extractingPreview)
            const Icon(Icons.movie_outlined, size: 48, color: Colors.white38),
          if (_extractingPreview)
            const SizedBox(
              width: 20, height: 20,
              child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white54),
            ),
        ],
      ),
    );

    // FittedBox con contain fa scendere il preview in proporzione quando lo
    // spazio è più stretto di quanto richiesto dal rapporto della clip, così
    // si adatta a qualsiasi finestra senza mai sforzare i vincoli del padre.
    return FittedBox(
      fit: BoxFit.contain,
      alignment: Alignment.center,
      child: SizedBox(
        width: _videoWidth.toDouble(),
        height: _videoHeight.toDouble(),
        child: container,
      ),
    );
  }

  Widget _buildPlayerControls(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Timeline con playhead e marcatori in/out visibili.
        LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            final totalMs = _duration.inMilliseconds.toDouble().clamp(1.0, double.infinity);

            double xOf(Duration d) =>
                (d.inMilliseconds / _duration.inMilliseconds).clamp(0.0, 1.0) * width;
            return Stack(
              alignment: Alignment.centerLeft,
              children: [
                SliderTheme(
                  data: SliderTheme.of(context).copyWith(trackHeight: 4),
                  child: Slider(
                    value: (_position.inMilliseconds.toDouble()).clamp(0.0, totalMs),
                    max: totalMs,
                    onChanged: _busy ? null : (v) {
                      setState(() {
                        _position = Duration(milliseconds: v.round());
                      });
                      _refreshPreview();
                    },
                  ),
                ),
                // Segmento marcato evidenziato sopra la timeline.
                if (_inPoint != null)
                  Positioned(
                    left: xOf(_inPoint!),
                    width: _outPoint != null && _outPoint! > _inPoint!
                        ? xOf(_outPoint!) - xOf(_inPoint!)
                        : 0,
                    child: Container(
                      height: 4,
                      color: Colors.blueAccent.withValues(alpha: 0.5),
                    ),
                  ),
                // Marcatore "In".
                if (_inPoint != null)
                  Positioned(
                    left: (xOf(_inPoint!) - 2).clamp(0, width - 4),
                    child: Container(
                      width: 4, height: 16,
                      decoration: BoxDecoration(color: Colors.greenAccent, borderRadius: BorderRadius.circular(2)),
                    ),
                  ),
                // Marcatore "Out".
                if (_outPoint != null)
                  Positioned(
                    left: (xOf(_outPoint!) - 2).clamp(0, width - 4),
                    child: Container(
                      width: 4, height: 16,
                      decoration: BoxDecoration(color: Colors.redAccent, borderRadius: BorderRadius.circular(2)),
                    ),
                  ),
              ],
            );
          },
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            IconButton.filled(
              onPressed: _duration > Duration.zero && !_busy ? _togglePlayback : null,
              icon: Icon(_isPlaying ? Icons.stop : Icons.play_arrow),
              tooltip: _isPlaying ? l10n.pause : l10n.playLabel,
            ),
            const SizedBox(width: 12),
            Text(
              '${_formatTime(_position)} / ${_formatTime(_duration)}',
              style: const TextStyle(fontSize: 13),
            ),
            const Spacer(),
            // Etichetta segmento marcato (o indicazione che è attiva l'intera clip).
            if (_inPoint != null || _outPoint != null)
              Flexible(
                child: Text(
                  'In ${_formatTime(_inPoint ?? Duration.zero)} → '
                  'Out ${_formatTime(_outPoint ?? _duration)}',
                  style: const TextStyle(fontSize: 12),
                  overflow: TextOverflow.ellipsis,
                ),
              )
            else
              Flexible(
                child: Text(
                  l10n.editorWholeClip,
                  style: TextStyle(fontSize: 12, color: Colors.grey.shade500),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildSegmentControls(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      alignment: WrapAlignment.start,
      children: [
        OutlinedButton.icon(
          onPressed: _clipPath == null || !_segmentValid ? null : () {
            _pushUndo();
            setState(() => _inPoint = _position);
          },
          icon: const Icon(Icons.bookmark_add_outlined, size: 18),
          label: Text(l10n.markStart),
        ),
        OutlinedButton.icon(
          onPressed: _clipPath == null || !_segmentValid ? null : () {
            _pushUndo();
            setState(() => _outPoint = _position);
          },
          icon: const Icon(Icons.bookmark_remove_outlined, size: 18),
          label: Text(l10n.markEnd),
        ),
        ElevatedButton.icon(
          onPressed: _clipPath == null || !_segmentValid || _busy ? null : _cutSegment,
          icon: const Icon(Icons.content_cut),
          label: Text(l10n.cutSegment),
          style: ElevatedButton.styleFrom(
            backgroundColor: Colors.red.shade700,
            foregroundColor: Colors.white,
          ),
        ),
        ElevatedButton.icon(
          onPressed: _clipPath == null || !_segmentValid || _busy ? null : _copySegment,
          icon: const Icon(Icons.copy),
          label: Text(l10n.copySegment),
        ),
        OutlinedButton.icon(
          onPressed: _clipboard.isEmpty || _busy ? null : _pasteClips,
          icon: const Icon(Icons.content_paste),
          label: Text('${l10n.pasteClips} (${_clipboard.length})'),
        ),
        if (_inPoint != null || _outPoint != null)
          OutlinedButton.icon(
            onPressed: _busy ? null : () {
              _pushUndo();
              setState(() {
                _inPoint = null;
                _outPoint = null;
              });
              _refreshPreview();
            },
            icon: const Icon(Icons.restart_alt, size: 18),
            label: Text(l10n.resetMarkers),
          ),
        OutlinedButton.icon(
          onPressed: _undoStack.isEmpty || _busy ? null : _undo,
          icon: const Icon(Icons.undo, size: 18),
          label: Text(l10n.undo),
        ),
      ],
    );
  }
}

/// Snapshot dello stato dell'editor per la funzione Undo.
class _EditorSnapshot {
  final String? clipPath;
  final Duration position;
  final Duration? inPoint;
  final Duration? outPoint;
  final List<String> clipboard;

  const _EditorSnapshot({
    required this.clipPath,
    required this.position,
    required this.inPoint,
    required this.outPoint,
    required this.clipboard,
  });
}
