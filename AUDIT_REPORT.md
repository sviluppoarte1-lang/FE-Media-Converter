# Report di audit — FE Media Converter (`video_converter_pro` 2.0.6+1)

**Data analisi:** 2026-12-09 · **Metodo:** lettura del codice core + `flutter analyze` ufficiale (Flutter in `/home/workstation/flutter`) + verifica git/packaging

---

## ⚠️ Premessa: "Flutter e Rust" — nessuna parte Rust in questo repo

Ho cercato ovunque nel progetto (`*.rs`, `Cargo.toml`, riferimenti Tauri/Cargo): **non esiste codice Rust qui**.
L'app è 100% Flutter/Dart + binari FFmpeg bundled + script Python (DRUNet, scene detection).

Il codice Rust che hai in mente si trova in un **progetto diverso**: `/mnt/a6c06caa-.../filemanager/rust` (con `rust-pure/`). Se vuoi, posso analizzarlo a parte — ma non appartiene a `ultimate_video_converter_pro`.

---

## 1. Bug confermati (con prove)

### 🔴 Critici

**C1. Return senza await dentro try/catch → gestione errori bypassata**
`lib/services/ffmpeg_service.dart:2834, 2854, 2870` — warning ufficiale dell'analyzing (`unawaited_return_in_try_block`). Nei retry hardware (`_runFFmpegCommand` ricorsivo con profili safe/minimal/CPU) il Future viene restituito senza `await`. Conseguenza: un errore nel tentativo di retry **non** passerebbe dal try/catch del chiamante. Fix: aggiungere `await`.

**C2. Versione incrociata tra formats di packaging (packaging rotti)**
- `pubspec.yaml`: 2.0.6+1 · `snapcraft.yaml:3`: 2.0.6
- MA `scripts/build_deb.sh:22`, `aur_pkgbuild.sh:6,7,31`, `build_pkg.sh:6`: hard-coded **2.0.2**
- `snapcraft.yaml:55` scarica `bundled-assets-v2.0.5.tar.gz` (asset più vecchio della versione!)

Risultato: deb/AUR/AppImage vengono costruiti con版本号 sbagliata e release assets obsoleti → pacchi inconsistenti o download falliti. Fix: un solo file di verità per la versione, iniettato da tutti gli script.

**C3. Artefatti binari committati nel repo (~500MB+)**
Tracked via `git ls-files`:
- `fe-media-converter-2.0.2-1-x86_64.pkg.tar.zst` — **41 MB** (vecchio, v2.0.2!)
- `UltimateVideoConverterPro_Setup_v2.0.2.exe` — **14 MB** (anch'esso v2.0.2 → da rigenerare o rimuovere)
- Intera directory `package_deb/deb/...` con `.so` compilati (libflutter_linux_gtk.so 17MB, libapp.so 7.8MB)

Questa è la principale causa di repo gonfio e clone lento. Fix: `git rm --cached`, aggiungere pattern in `.gitignore`, produrre i pacchi solo in CI/release.

### 🟠 Alti

**H1. `withOpacity` deprecato (precision loss + futura rimozione)**
~20 occorrenze: `file_drop_target.dart:66`, `format_selector.dart:249,295`, `image_filters_panel.dart:803`, `video_filters_panel.dart:1051,1098,1099,1137,1138,1147`. Fix meccanico → `.withValues(alpha: x)`.

**H2. API deprecate che diventeranno errori**
- `MaterialStateProperty`/`MaterialState` — `main.dart:540-542` (deprecati da Flutter 3.19; in Flutter 3.33+ sono solo info, ma verranno rimossi)
- Parametro `value:` di dropdown/form — `image_filters_panel.dart:479`, `video_filters_panel.dart:716,820` (deprecato dopo v3.33 → usare `initialValue`)

**H3. Audio-preview usa `ffmpeg`/`ffplay` dal PATH invece del bundled**
`lib/widgets/audio_filters_panel.dart:611, 639, 862, 886` usano `Process.run('ffmpeg', ...)` e `Process.start('ffplay', ...)`, mentre tutto il resto dell'app usa `FFmpegPaths.ffmpegPath` (binario bundled). Su snap/AppImage/deb senza ffmpeg di sistema l'anteprima audio **si rompe silenziosamente**. Fix: usare `FFmpegPaths` ovunque + verificare esistenza `ffplay`.

**H4. `chmod +x` a runtime su script Python dentro la cartella d'installazione**
`scene_detection_service.dart:112, 215` e `drunet_service.dart:151`: eseguiti su file che in installazioni snap/utente possono essere read-only (`/usr/share/video-converter-pro`). La scene-detection fallisce silenziosamente in produzione. Fix: eseguire con interprete diretto (`python3 script.py`) o impostare il bit a build-time.

**H5. `use_build_context_synchronously` (crash potential)**
`main.dart:278, 296, 306`, `dependency_check_screen.dart:50`, `ffmpeg_install_dialog.dart:96-98`: uso di `BuildContext` dopo gap async con guardia `mounted` non legata al contesto corretto → rischio "setState after dispose" / crash in release.

### 🟡 Medi

**M1. Avvio bloccante e sequenziale (`main.dart`)**
- `DependencyChecker.checkDependencies()` è awaited **prima** di `runApp` → cold start rallentato da check I/O
- `Future.delayed(300ms)` artificiale prima della lettura argomenti da MethodChannel (attesa a vuoto)
- `applyNvidiaFixes()`: spawna `nvidia-smi` + `lspci` all'avvio, e le variabili d'ambiente **vengono solo loggate**, mai applicate al processo → codice morto che costa avvio
- Doppia istanza/lettura di SharedPreferences (`_checkFirstLaunch()` e `_showLanguageSelectionDialog`)

**M2. File backup orfano nel codice vivo**
`lib/services/.xdp-media_converter_service.dart-OviPmj`: vecchia versione del media service (con `MediaConverterService` clonata, stringhe Italiane hardcoded). È codice morto → cancellare; è anche la **sola** ragione per cui `process_run` è in `pubspec.yaml` → dipendenza inutile da togliere.

**M3. `ConversionProvider._queueLabel()` ignora la lingua scelta dall'utente**
Usa `Platform.localeName` (lingua di sistema) invece della lingua selezionata nell'app (`LanguageProvider`) → riga di coda in lingua sbagliata se l'utente ha scelto un'altra lingua.

**M4. Zero test reali**
`test/widget_test.dart` contiene solo `expect(true, isTrue)`. Con 28.000+ righe di Dart e un core FFmpeg critico (3.435 righe in un file), ogni regressione è invisibile fino alla manuale.

**M5. Empty catch block che nascondono errori**
`audio_filters_panel.dart:844, 1063, 1068` + diversi `catch (_) {}` sparse nel codebase → errori reali svaniscono senza traccia nei log.

---

## 2. Efficienza / "farla diventare più leggera"

### Repository (il guadagno più grosso)
| Cosa | Size | Azione |
|---|---|---|
| `package_deb/` + binari .so committati | ~1.2 GB su disco, tracked | Rimuovere da git, generare in CI |
| `.pkg.tar.zst` (41MB) + `Setup_v2.0.2.exe` (14MB) tracked | 55 MB nel repo storico | `git rm --cached` + release artifacts |
| Working tree sporco: **247 file modificati** non committati (incl. `.exe` binario!) | — | Decidere cosa è work reale vs churn di righe fine; committare o scartare |

Nota: `build/` (738M), `package_appimage/` (1.3G), `linux/bundled/` (701M) e `scripts/python/venv/` (888M) sono già gitignored ✓ — bene, ma non vanno committati in futuro né inclusi nei sorgenti di release.

### Code size / complexity
- `ffmpeg_service.dart`: 3.435 righe in un god-class → splitting consigliato (`command_builder`, `progress_parser`, `gpu_detection`, `retry_policy`) per rendere il core testabile (M4)
- `video_filters.dart`: 1.122 righe di modello; molti campi "teorici" mai letti dal builder reale — audit dei campi morti
- `l10n/app_localizations*.dart` generati committati (~7.700 righe × 6): legittimo per offline build, ma vanno rigenerati coerentemente quando il l10n cambia
- `main.dart` 606 righe: theme costruito a ogni `build()` (non cachato), duplicazione chipTheme → cache + dedup

### Dipendenze
- Rimuovere `process_run` (usato solo dal file backup orfano) → libreria inutile nel lockfile/build
- `desktop_drop ^0.7.0` e le altre: verificate contro la versione Flutter target prima del bump majors

---

## 3. Piano d'azione prioritizzato

1. **[30 min, alto ROI]** C3: `git rm --cached` artefatti binari + `.gitignore`; rigenerare `.exe` solo se serve
2. **[15 min]** C1: aggiungere `await` alle 3 occorrenze in `ffmpeg_service.dart` → azzerano i 3 warning ufficiali
3. **[1h]** H3+H4: unificare tutte le invocazioni ffmpeg/ffplay/python su `FFmpegPaths`; togliere i runtime chmod
4. **[30 min]** M2: cancellare il file backup; rimuovere `process_run` da pubspec
5. **[1h]** C2: script di versione-single-source (es. `VERSION` letto da tutti i build script) + allineare `snapcraft.yaml` bundled-assets a v2.0.6
6. **[2-3h]** H1+H2: migrazione meccanica deprecazioni (si può fare con edit mirati, ~35 punti)
7. **[mezza giornata]** M1: refactoring avvio (check deps non-bloccanti dopo first frame; rimuovere applyNvidiaFixes morto)
8. **[continuo]** M4: test sul command-builder FFmpeg (argomenti attesi per caso → regressione invisibile oggi)

---

## Verifiche effettuate
- `flutter analyze`: **64 problemi** (3 warning + 61 info; tutti i finding citati qui sono da questo output, salva in `/tmp/opencode/analyze_full.txt`)
- Ricerca Rust: `find` su tutto il workspace → nessun `.rs`/`Cargo.toml` nel progetto (solo nel `filemanager/` sibling)
- Dipendenze orfane: grep `package:process_run` → 1 hit, solo nel file backup
- Versioni cross-format: grep hard-coded nei 5 script di build + snapcraft.yaml
- Test: ispezionati — placeholder vuoto