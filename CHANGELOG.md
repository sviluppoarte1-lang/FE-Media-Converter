# Changelog

All notable changes to FE Media Converter are documented here.
Version numbers refer to `pubspec.yaml` / `snapcraft.yaml`.

## 2.1.1

### Fixed

- **"Open with → FE Media Converter" from the desktop now loads the file**:
  the GTK application was registered as non-unique, so a second process was
  spawned when the app was already running and the file path never reached
  Flutter. The app is now a single-instance application with
  `G_APPLICATION_HANDLES_OPEN`: paths are forwarded to the running instance
  over DBus and pushed to the UI in real time (also while it is starting).

## 2.1.0

### Added

- **Video Editor tab** (third tab on the home screen): load a clip, play it
  back with an external player (`ffplay -autoexit`), scrub with a position
  slider and a live frame preview extracted with FFmpeg (debounced).
- **In/Out markers and segment cutting**: mark start/end at the playhead, cut
  the selected segment (stream copy first, re-encode fallback) into a new file
  that replaces the source in the queue; timeline shows an In tick, an Out
  tick and the blue segment band with an `In → Out` label.
- **Copy/paste segments**: the current segment goes to an on-disk clipboard
  (`~/.video-converter-pro/editor_clipboard/`) and can be pasted back into the
  file selection from any session.
- **Undo in the editor**: bounded snapshot stack (30 steps) covering markers,
  cut, copy, paste; undoing a cut reloads the original clip and restores the
  main selection.
- **Startup donation banner**: one-time banner on launch ("This app is free…")
  with a Close action and automatic dismissal after 5 seconds.

### Changed

- Editor tab auto-syncs with the last video selected on the home screen, and
  the layout adapts to small windows (preview constrained to remaining space,
  `FittedBox` scaling — no overflow on short or full-screen windows).
- All expandable sections start collapsed at launch; users open only what they
  need.
- Release builds: `--split-debug-info` + `--obfuscate` enabled in every build
  script (deb, AppImage, RPM, AUR, arch pkg).
- UI consistency: unified card theming (elevation 4 → 2) and removed a
  redundant icon from the conversion queue header.
- `requirements.txt` no longer pulls PyTorch/CUDA (~7 GB venv); DRUNet runs on
  ONNX Runtime, fresh Python environments are ~900 MB.

### Fixed

- Selected files coming from the file picker or drag & drop now reach the
  editor tab (previously only `addFiles` updated it).
- Queue row labels use the language selected in the app instead of the system
  locale.
- Audio preview playback (`ffmpeg`/`ffplay`) uses the bundled binaries via
  `FFmpegPaths`, fixing silent breakage on snap/AppImage/deb installs where no
  system FFmpeg is present.
- Python helper scripts are invoked with an explicit interpreter instead of a
  runtime `chmod +x` on potentially read-only install directories.
- `.deb` first-launch Python setup failing with "ensurepip is not available" /
  permission errors: the venv is now created per-user at
  `~/.local/share/fe-media-converter/python-venv` instead of root-owned
  `/usr/share/video-converter-pro/scripts/python/venv`; `python3-venv` moved
  from `Recommends` to `Depends`; `setup_python_env.sh` pre-checks `ensurepip`
  and writability with actionable errors (distinct exit codes); DRUNet / scene
  / models services prefer the user venv with legacy fallback; the setup
  dialog shows the venv path and the `sudo apt install python3-venv
  python3-pip` hint on failure.

### Removed

- Internal audit report (`AUDIT_REPORT.md`) — its content is covered by this
  changelog and the repository history.
- ~300 emoji from log strings and comments across `lib/`; UI title and
  media-type icons no longer depend on emoji glyphs (Material Icons now).
- Dead code: `PixelQualityAnalyzer`, `VapourSynthIntegration`.
- The stale `Windows Ver/` snapshot (version 2.0.2 duplicate tree).
- Leftover patch-instruction comments (`AGGIUNGI QUESTI CAMPI`, `NUOVO:`,
  `CORREZIONE n:`, `IMPORTANTE:` banners).

## 2.0.6

- Snap rebuilt on `core24` with the GNOME 46 platform and the `gpu-2404`
  wrapper (Mesa via the `mesa-2404` content snap).
- Fixes the `libEGL: DRI_Mesa` startup crash on recent distros
  (verified on Kubuntu 26.04) and the Adwaita `gtk.css`/`color.css` theme
  error.
- Dropped snap environment overrides that fought `desktop-launch`
  (`TMPDIR`, forced software GL, forced `GTK_THEME`, manual
  `GSETTINGS_SCHEMA_DIR`); kept `GDK_BACKEND=x11` for Plasma/Wayland stability.
- `platforms/amd64` key required by the `core24` base.

## 2.0.5

- DRUNet converted to ONNX: no more PyTorch runtime dependency for AI denoise.
- FFmpeg 9 static binaries and the DRUNet model bundled inside the app; no
  external download needed at runtime.
- Snap: removed broken linker overrides (`ld.gold`/`ld.lld`), dropped unused
  native plugins and the unused `libonnxruntime.so`, added the
  `browser-support` plug, bundled `zenity` for the file picker.
- Editor panels reworked (video/image filters, quality settings), full UI
  translations (EN, IT, FR, DE, ES, PT), FPS sanitizer, Python env setup flow.

## 2.0.2

- `.deb` package with everything integrated under
  `/usr/share/video-converter-pro/`: bundled FFmpeg/`ffprobe`, DRUNet models
  (`.onnx` + `.pth`), `scripts/python` (DRUNet denoiser, scene detector,
  Python environment setup).
- Snap Store support, desktop integration, AppStream metadata.
- Snap confinement handling: snap environment detection, `$HOME` output
  fallback, guided FFmpeg install skipped when bundled.
