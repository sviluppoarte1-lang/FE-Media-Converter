import 'package:flutter/material.dart';
import 'package:video_converter_pro/l10n/app_localizations.dart';
import 'package:video_converter_pro/models/frame_export.dart';

/// Pannello per l'estrazione di frame dal video come immagini.
class FrameExtractionPanel extends StatefulWidget {
  final FrameExtractionSettings settings;
  final ValueChanged<FrameExtractionSettings> onChanged;

  const FrameExtractionPanel({
    super.key,
    required this.settings,
    required this.onChanged,
  });

  @override
  State<FrameExtractionPanel> createState() => _FrameExtractionPanelState();
}

class _FrameExtractionPanelState extends State<FrameExtractionPanel> {
  late final TextEditingController _prefixCtrl;
  late final TextEditingController _intervalCtrl;
  late final TextEditingController _maxFramesCtrl;

  @override
  void initState() {
    super.initState();
    _prefixCtrl = TextEditingController(text: widget.settings.prefix);
    _intervalCtrl =
        TextEditingController(text: widget.settings.intervalSeconds.toStringAsFixed(1));
    _maxFramesCtrl = TextEditingController(text: widget.settings.maxFrames.toString());
  }

  @override
  void dispose() {
    _prefixCtrl.dispose();
    _intervalCtrl.dispose();
    _maxFramesCtrl.dispose();
    super.dispose();
  }

  double _numOr(String text, double fallback) =>
      double.tryParse(text.trim().replaceAll(',', '.')) ?? fallback;

  void _emit() {
    widget.onChanged(
      FrameExtractionSettings(
        maxFrames: (_numOr(_maxFramesCtrl.text, widget.settings.maxFrames.toDouble())).clamp(1, 500).toInt(),
        prefix: _prefixCtrl.text.trim().isEmpty ? 'frame_' : _prefixCtrl.text.trim(),
        intervalSeconds: _numOr(_intervalCtrl.text, widget.settings.intervalSeconds).clamp(0.1, 60.0),
        useSceneDetection: widget.settings.useSceneDetection,
      ),
    );
  }

  void _toggleScene(bool value) {
    setState(() {});
    widget.onChanged(
      FrameExtractionSettings(
        maxFrames: (_numOr(_maxFramesCtrl.text, widget.settings.maxFrames.toDouble())).clamp(1, 500).toInt(),
        prefix: _prefixCtrl.text.trim().isEmpty ? 'frame_' : _prefixCtrl.text.trim(),
        intervalSeconds: _numOr(_intervalCtrl.text, widget.settings.intervalSeconds).clamp(0.1, 60.0),
        useSceneDetection: value,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final s = widget.settings;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.photo_library_outlined,
                    size: 20, color: Theme.of(context).colorScheme.primary),
                const SizedBox(width: 8),
                Text(
                  l10n.framesSectionTitle,
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                ),
              ],
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _prefixCtrl,
              decoration: InputDecoration(
                labelText: l10n.framesPrefixLabel,
                border: const OutlineInputBorder(),
              ),
              onChanged: (_) => _emit(),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _maxFramesCtrl,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      labelText: l10n.framesMaxLabel,
                      border: const OutlineInputBorder(),
                    ),
                    onChanged: (_) => _emit(),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _intervalCtrl,
                    keyboardType: TextInputType.number,
                    enabled: !s.useSceneDetection,
                    decoration: InputDecoration(
                      labelText: l10n.framesIntervalLabel,
                      border: const OutlineInputBorder(),
                    ),
                    onChanged: (_) => _emit(),
                  ),
                ),
              ],
            ),
            SwitchListTile.adaptive(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text(l10n.framesSceneDetectionLabel,
                  style: const TextStyle(fontSize: 13)),
              subtitle: Text(l10n.framesSceneDetectionSubtitle,
                  style: const TextStyle(fontSize: 12)),
              value: s.useSceneDetection,
              onChanged: _toggleScene,
            ),
          ],
        ),
      ),
    );
  }
}

/// Pannello per la creazione di una GIF animata da un segmento del video.
class GifPanel extends StatefulWidget {
  final GifSettings settings;
  final ValueChanged<GifSettings> onChanged;

  const GifPanel({
    super.key,
    required this.settings,
    required this.onChanged,
  });

  @override
  State<GifPanel> createState() => _GifPanelState();
}

class _GifPanelState extends State<GifPanel> {
  late final TextEditingController _startCtrl;
  late final TextEditingController _endCtrl;
  late final TextEditingController _fpsCtrl;
  late final TextEditingController _widthCtrl;

  @override
  void initState() {
    super.initState();
    final s = widget.settings;
    _startCtrl = TextEditingController(text: s.startSeconds.toStringAsFixed(1));
    _endCtrl = TextEditingController(text: s.endSeconds.toStringAsFixed(1));
    _fpsCtrl = TextEditingController(text: s.fps.toString());
    _widthCtrl = TextEditingController(text: s.width.toString());
  }

  @override
  void dispose() {
    _startCtrl.dispose();
    _endCtrl.dispose();
    _fpsCtrl.dispose();
    _widthCtrl.dispose();
    super.dispose();
  }

  double _numOr(String text, double fallback) =>
      double.tryParse(text.trim().replaceAll(',', '.')) ?? fallback;

  void _emit() {
    widget.onChanged(
      GifSettings(
        startSeconds: _numOr(_startCtrl.text, widget.settings.startSeconds).clamp(0.0, 3600.0),
        endSeconds: _numOr(_endCtrl.text, widget.settings.endSeconds).clamp(0.1, 3600.0),
        fps: (_numOr(_fpsCtrl.text, widget.settings.fps.toDouble())).clamp(2, 30).toInt(),
        width: _numOr(_widthCtrl.text, widget.settings.width.toDouble()).clamp(0, 1920).toInt(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.gif_box_outlined,
                    size: 20, color: Theme.of(context).colorScheme.primary),
                const SizedBox(width: 8),
                Text(
                  l10n.gifSectionTitle,
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _startCtrl,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      labelText: l10n.gifStartLabel,
                      border: const OutlineInputBorder(),
                    ),
                    onChanged: (_) => _emit(),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _endCtrl,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      labelText: l10n.gifEndLabel,
                      border: const OutlineInputBorder(),
                    ),
                    onChanged: (_) => _emit(),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _fpsCtrl,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      labelText: l10n.gifFpsLabel,
                      border: const OutlineInputBorder(),
                    ),
                    onChanged: (_) => _emit(),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _widthCtrl,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      labelText: l10n.gifWidthLabel,
                      border: const OutlineInputBorder(),
                    ),
                    onChanged: (_) => _emit(),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}