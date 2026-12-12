import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import 'package:video_converter_pro/l10n/app_localizations.dart';
import 'package:video_converter_pro/models/watermark_settings.dart';

/// Pannello per applicare un watermark (immagine o clip video) al video.
/// Permette di scegliere il file sorgente, la posizione, l'opacità e la
/// scala relativa alla larghezza del video.
class WatermarkPanel extends StatefulWidget {
  final WatermarkSettings watermark;
  final ValueChanged<WatermarkSettings> onWatermarkChanged;

  const WatermarkPanel({
    super.key,
    required this.watermark,
    required this.onWatermarkChanged,
  });

  @override
  State<WatermarkPanel> createState() => _WatermarkPanelState();
}

class _WatermarkPanelState extends State<WatermarkPanel> {
  static const List<String> _allowedImageExt = [
    'png', 'jpg', 'jpeg', 'webp', 'bmp', 'tif', 'tiff',
  ];
  static const List<String> _allowedVideoExt = [
    'mp4', 'mov', 'mkv', 'avi', 'webm', 'gif',
  ];

  Future<void> _pickSource() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: [..._allowedImageExt, ..._allowedVideoExt],
      allowMultiple: false,
      withData: false,
    );
    if (result == null || result.files.isEmpty) return;
    final path = result.files.single.path;
    if (path == null) return;

    setState(() {
      // Conserva la posizione scelta dall'utente ai picking successivi.
      widget.onWatermarkChanged(
        WatermarkSettings(
          enabled: true,
          sourcePath: path,
          position: widget.watermark.position,
          opacity: widget.watermark.opacity,
          scale: widget.watermark.scale,
        ),
      );
    });
  }

  void _toggleEnabled(bool value) {
    setState(() {});
    widget.onWatermarkChanged(
      WatermarkSettings(
        enabled: value,
        sourcePath: widget.watermark.sourcePath,
        position: widget.watermark.position,
        opacity: widget.watermark.opacity,
        scale: widget.watermark.scale,
      ),
    );
  }

  void _changePosition(WatermarkPosition pos) {
    setState(() {});
    widget.onWatermarkChanged(
      WatermarkSettings(
        enabled: widget.watermark.enabled,
        sourcePath: widget.watermark.sourcePath,
        position: pos,
        opacity: widget.watermark.opacity,
        scale: widget.watermark.scale,
      ),
    );
  }

  void _changeOpacity(double value) {
    setState(() {});
    widget.onWatermarkChanged(
      WatermarkSettings(
        enabled: widget.watermark.enabled,
        sourcePath: widget.watermark.sourcePath,
        position: widget.watermark.position,
        opacity: value,
        scale: widget.watermark.scale,
      ),
    );
  }

  void _changeScale(double value) {
    setState(() {});
    widget.onWatermarkChanged(
      WatermarkSettings(
        enabled: widget.watermark.enabled,
        sourcePath: widget.watermark.sourcePath,
        position: widget.watermark.position,
        opacity: widget.watermark.opacity,
        scale: value,
      ),
    );
  }

  String _positionLabel(AppLocalizations l10n, WatermarkPosition pos) {
    switch (pos) {
      case WatermarkPosition.topLeft:
        return l10n.posTopLeft;
      case WatermarkPosition.topRight:
        return l10n.posTopRight;
      case WatermarkPosition.bottomLeft:
        return l10n.posBottomLeft;
      case WatermarkPosition.bottomRight:
        return l10n.posBottomRight;
      case WatermarkPosition.center:
        return l10n.posCenter;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final wm = widget.watermark;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.branding_watermark_outlined,
                    size: 20, color: Theme.of(context).colorScheme.primary),
                const SizedBox(width: 8),
                Text(
                  l10n.watermarkSectionTitle,
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                ),
                const Spacer(),
                Switch.adaptive(value: wm.enabled, onChanged: _toggleEnabled),
              ],
            ),
            if (wm.enabled) ...[
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.image_outlined, size: 18),
                      label: Text(
                        wm.sourcePath != null
                            ? wm.sourcePath!.split('/').last
                            : l10n.watermarkSelectFile,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 13),
                      ),
                      onPressed: _pickSource,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<WatermarkPosition>(
                      initialValue: wm.position,
                      decoration: InputDecoration(
                        labelText: l10n.watermarkPositionLabel,
                        border: const OutlineInputBorder(),
                      ),
                      items: WatermarkPosition.values
                          .map((p) => DropdownMenuItem(
                                value: p,
                                child: Text(_positionLabel(l10n, p),
                                    style: const TextStyle(fontSize: 13)),
                              ))
                          .toList(),
                      onChanged: (p) => p != null ? _changePosition(p) : null,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Text(l10n.watermarkOpacityLabel, style: const TextStyle(fontSize: 13)),
                  Expanded(
                    child: Slider(
                      min: 0.0,
                      max: 1.0,
                      divisions: 20,
                      label: wm.opacity.toStringAsFixed(2),
                      value: wm.opacity.clamp(0.0, 1.0),
                      onChanged: _changeOpacity,
                    ),
                  ),
                ],
              ),
              Row(
                children: [
                  Text(l10n.watermarkScaleLabel, style: const TextStyle(fontSize: 13)),
                  Expanded(
                    child: Slider(
                      min: 0.05,
                      max: 2.0,
                      divisions: 39,
                      label: '${(wm.scale * 100).toStringAsFixed(0)}%',
                      value: wm.scale.clamp(0.05, 2.0),
                      onChanged: _changeScale,
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}