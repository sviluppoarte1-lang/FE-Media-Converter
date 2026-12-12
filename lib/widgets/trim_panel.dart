import 'package:flutter/material.dart';
import 'package:video_converter_pro/l10n/app_localizations.dart';
import 'package:video_converter_pro/models/trim_settings.dart';

/// Pannello per il taglio (trim) del segmento video/audio da convertire.
/// Supporta inizio/fine in secondi o timecode HH:MM:SS(.mmm) e la modalità
/// di taglio lossless `-c copy`.
class TrimPanel extends StatefulWidget {
  final TrimSettings trim;
  final ValueChanged<TrimSettings> onTrimChanged;

  const TrimPanel({
    super.key,
    required this.trim,
    required this.onTrimChanged,
  });

  @override
  State<TrimPanel> createState() => _TrimPanelState();
}

class _TrimPanelState extends State<TrimPanel> {
  late final TextEditingController _startCtrl;
  late final TextEditingController _endCtrl;

  @override
  void initState() {
    super.initState();
    _startCtrl = TextEditingController(text: widget.trim.startSeconds.toStringAsFixed(2));
    _endCtrl = TextEditingController(
      text: widget.trim.endSeconds > 0
          ? widget.trim.endSeconds.toStringAsFixed(2)
          : '',
    );
  }

  @override
  void dispose() {
    _startCtrl.dispose();
    _endCtrl.dispose();
    super.dispose();
  }

  /// Interpreta il testo inserito: accetta sia secondi decimali sia timecode.
  double? _parseField(String text) {
    final t = text.trim();
    if (t.isEmpty) return null;
    final direct = double.tryParse(t.replaceAll(',', '.'));
    if (direct != null) return direct < 0 ? null : direct;
    // Timecode HH:MM:SS(.mmm): split su ':' e combinazione pesata.
    final parts = t.split(':');
    if (parts.length == 2 || parts.length == 3) {
      double h = 0, m = 0, s = 0;
      try {
        if (parts.length == 3) {
          h = double.parse(parts[0].replaceAll(',', '.'));
          m = double.parse(parts[1].replaceAll(',', '.'));
          s = double.parse(parts[2].replaceAll(',', '.'));
        } else {
          m = double.parse(parts[0].replaceAll(',', '.'));
          s = double.parse(parts[1].replaceAll(',', '.'));
        }
      } catch (_) {
        return null;
      }
      final total = h * 3600 + m * 60 + s;
      return total.isFinite && total >= 0 ? total : null;
    }
    return null;
  }

  void _emitChange() {
    final start = _parseField(_startCtrl.text) ?? 0.0;
    final endRaw = _parseField(_endCtrl.text);
    final end = endRaw ?? 0.0;
    widget.onTrimChanged(
      TrimSettings(
        enabled: widget.trim.enabled,
        startSeconds: start,
        endSeconds: end,
        losslessCopy: widget.trim.losslessCopy,
      ),
    );
  }

  void _toggleEnabled(bool value) {
    setState(() {});
    _emitChangeWithEnabled(value);
  }

  void _emitChangeWithEnabled(bool enabled) {
    final start = _parseField(_startCtrl.text) ?? 0.0;
    final end = _parseField(_endCtrl.text) ?? 0.0;
    widget.onTrimChanged(
      TrimSettings(
        enabled: enabled,
        startSeconds: start,
        endSeconds: end,
        losslessCopy: widget.trim.losslessCopy,
      ),
    );
  }

  void _toggleLossless(bool value) {
    setState(() {});
    widget.onTrimChanged(
      TrimSettings(
        enabled: widget.trim.enabled,
        startSeconds: _parseField(_startCtrl.text) ?? 0.0,
        endSeconds: _parseField(_endCtrl.text) ?? 0.0,
        losslessCopy: value,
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
                Icon(Icons.crop, size: 20, color: Theme.of(context).colorScheme.primary),
                const SizedBox(width: 8),
                Text(
                  l10n.trimSectionTitle,
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                ),
                const Spacer(),
                Switch.adaptive(
                  value: widget.trim.enabled,
                  onChanged: _toggleEnabled,
                ),
              ],
            ),
            if (widget.trim.enabled) ...[
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _startCtrl,
                      decoration: InputDecoration(
                        labelText: l10n.trimStartLabel,
                        hintText: '0.00',
                        border: const OutlineInputBorder(),
                        helperText: l10n.trimTimecodeHelp,
                      ),
                      onChanged: (_) => _emitChange(),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextField(
                      controller: _endCtrl,
                      decoration: InputDecoration(
                        labelText: l10n.trimEndLabel,
                        hintText: '—',
                        border: const OutlineInputBorder(),
                      ),
                      onChanged: (_) => _emitChange(),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              CheckboxListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: Text(l10n.trimLosslessLabel, style: const TextStyle(fontSize: 13)),
                subtitle: Text(
                  l10n.trimLosslessSubtitle,
                  style: const TextStyle(fontSize: 12),
                ),
                value: widget.trim.losslessCopy,
                onChanged: (v) => _toggleLossless(v ?? true),
              ),
            ],
          ],
        ),
      ),
    );
  }
}