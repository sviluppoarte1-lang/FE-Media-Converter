import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:provider/provider.dart';
import 'package:video_converter_pro/providers/conversion_provider.dart';
import 'package:video_converter_pro/providers/settings_provider.dart';
import 'package:video_converter_pro/providers/language_provider.dart';
import 'package:video_converter_pro/screens/home_screen.dart';
import 'package:video_converter_pro/screens/dependency_check_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_converter_pro/l10n/app_localizations.dart';
import 'package:video_converter_pro/services/dependency_checker.dart';
import 'package:video_converter_pro/services/models_manager_service.dart';
import 'package:video_converter_pro/widgets/models_download_dialog.dart';
import 'package:video_converter_pro/widgets/python_env_setup_dialog.dart';
import 'package:video_converter_pro/services/python_env_setup_service.dart';
import 'package:video_converter_pro/utils/app_log.dart';

/// Nota: in passato questa funzione ([applyNvidiaFixes]) rilevava i driver
/// NVIDIA spawnavano `nvidia-smi`/`lspci` a ogni avvio e "applicavano" solo
/// variabili d'ambiente loggate — mai realmente impostate sul processo
/// (in Dart non è possibile: l'env viene ereditato dal wrapper di avvio).
/// Era quindi codice morto che rallentava il cold start: rimosso.
/// Se servono fix specifici per i driver 580/590, vanno impostati nel
/// wrapper/packaging (es. snap, AppImage, script di avvio), non qui.

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  if (Platform.isLinux) {
    try {
      final waylandDisplay = Platform.environment['WAYLAND_DISPLAY'];
      final gdkBackend = Platform.environment['GDK_BACKEND'];

      if (waylandDisplay != null && gdkBackend != 'x11') {
        appLog('[Wayland] Rilevato Wayland. Per migliori prestazioni, considera di usare X11.');
        appLog('[Wayland] L\'app tenterà di usare X11 automaticamente se disponibile.');
      }
    } catch (e) {
      appLog('[Wayland] Errore durante check Wayland: $e');
    }
  }

  FlutterError.onError = (FlutterErrorDetails details) {
    FlutterError.presentError(details);
    appLog('[FlutterError] ${details.exception}');
    appLog('[FlutterError] Stack: ${details.stack}');
  };

  PlatformDispatcher.instance.onError = (error, stack) {
    appLog('[PlatformError] $error');
    appLog('[PlatformError] Stack: $stack');
    return true; // Previene il crash
  };

  runZonedGuarded(
    () async {
      final SharedPreferences prefs = await SharedPreferences.getInstance();

      // Il check delle dipendenze NON blocca più l'avvio: parte subito e il
      // risultato viene mostrato (o risolto) dopo il primo frame. Prima si
      // aspettava in modo sequenziale prima di runApp, rallentando il cold
      // start con I/O inutile.
      final dependencyStatus = DependencyChecker.checkDependencies();

      List<String>? initialFiles;
      if (Platform.isLinux) {
        try {
          const methodChannel = MethodChannel('com.videoconverterpro/args');
          final result = await methodChannel.invokeMethod<List>('getCommandLineArguments').timeout(
            const Duration(seconds: 2),
            onTimeout: () {
              if (kDebugMode) {
                appLog('Timeout lettura argomenti riga di comando');
              }
              return null;
            },
          );
          
          if (kDebugMode && result != null) {
            appLog('Argomenti ricevuti: $result');
          }
          
          if (result != null && result.isNotEmpty) {
            initialFiles = <String>[];
            for (final arg in result) {
              if (arg is String) {
                String filePath = arg;
                
                if (filePath.startsWith('file://')) {
                  filePath = filePath.substring(7);
                  filePath = Uri.decodeComponent(filePath);
                }
                
                if (!filePath.startsWith('/')) {
                  filePath = '${Directory.current.path}/$filePath';
                }
                
                filePath = filePath.trim();
                if (filePath.endsWith('/')) {
                  filePath = filePath.substring(0, filePath.length - 1);
                }
                
                final file = File(filePath);
                if (await file.exists()) {
                  initialFiles.add(filePath);
                  if (kDebugMode) {
                    appLog('File valido aggiunto: $filePath');
                  }
                } else if (kDebugMode) {
                  appLog('File non trovato: $filePath');
                }
              }
            }
            if (initialFiles.isEmpty) {
              initialFiles = null;
            } else if (kDebugMode) {
              appLog('Totale file validi: ${initialFiles.length}');
            }
          }
        } catch (e, stackTrace) {
          if (kDebugMode) {
            appLog('Errore lettura argomenti riga di comando: $e');
            appLog('Stack trace: $stackTrace');
          }
        }
      }

      final settingsProvider = SettingsProvider(prefs);
      
      runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: settingsProvider),
        ChangeNotifierProvider(
          create: (_) {
            final conversionProvider = ConversionProvider();
            conversionProvider.setSettingsProvider(settingsProvider);
            return conversionProvider;
          },
        ),
        ChangeNotifierProvider(create: (_) => LanguageProvider(prefs)),
      ],
      child: VideoConverterApp(
        dependencyStatus: dependencyStatus,
        initialFiles: initialFiles,
        prefs: prefs,
      ),
    ),
      );
    },
    (error, stack) {
      appLog('[ZoneError] $error');
      appLog('[ZoneError] Stack: $stack');
    },
  );
}

class VideoConverterApp extends StatefulWidget {
  final Future<Map<String, dynamic>> dependencyStatus;
  final List<String>? initialFiles;
  /// Istanza SharedPreferences già caricata in [main]: la si riusa nei dialoghi
  /// di primo avvio invece di rileggerla da disco a ogni chiamata.
  final SharedPreferences prefs;

  const VideoConverterApp({super.key, required this.dependencyStatus, this.initialFiles, required this.prefs});

  @override
  State<VideoConverterApp> createState() => _VideoConverterAppState();
}

class _VideoConverterAppState extends State<VideoConverterApp> {
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();

  // Stato delle dipendenze: null finché il check non è completato (l'app
  // mostra uno splash minimale invece di bloccare l'avvio su I/O).
  Map<String, dynamic>? _dependencyStatus;

  // Riuso della stessa istanza SharedPreferences letta all'avvio (passata dal
  // costruttore): evita letture ridondanti nei dialoghi di primo avvio.
  late SharedPreferences _prefs;

  @override
  void initState() {
    super.initState();
    _prefs = widget.prefs;
    widget.dependencyStatus.then((status) {
      if (!mounted) return;
      setState(() => _dependencyStatus = status);
    });
    _checkFirstLaunch();
  }

  BuildContext? get _dialogContext => _navigatorKey.currentContext;
  
  Future<void> _checkFirstLaunch() async {
    final isFirstLaunch = _prefs.getBool('first_launch') ?? true;
    final languageSelected = _prefs.getBool('language_selected') ?? false;

    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      if (_dialogContext == null) return;

      if (isFirstLaunch && !languageSelected) {
        await _showLanguageSelectionDialog();
        if (!mounted) return;
      }

      await _ensurePythonEnvAtStartup();
      if (!mounted) return;

      await _ensureDrunetModelAtStartup();
    });
  }

  /// Optional Python venv + pip deps (DRUNet / scene tools): off .deb postinst, first launch with dialog.
  Future<void> _ensurePythonEnvAtStartup() async {
    if (!mounted) return;
    // Il check dipendenze potrebbe non essere ancora completo: se il file non
    // è disponibile, rimanda il controllo al completamento del future.
    final status = await widget.dependencyStatus;
    if (!mounted) return;
    if (status['available'] != true) return;
    if (!PythonEnvSetupService.shouldOfferSetup()) return;

    final prefs = _prefs;
    if (!mounted) return;
    if (prefs.getBool(PythonEnvSetupService.prefsKeyCompleted) == true) return;
    if (prefs.getBool(PythonEnvSetupService.prefsKeySkipped) == true) return;

    final ctx = _dialogContext;
    if (ctx == null || !mounted) return;

    await showDialog<void>(
      context: ctx,
      barrierDismissible: false,
      builder: (context) => const PythonEnvSetupDialog(),
    );
  }

  /// Se il modello DRUNet non è presente e l'utente non ha scelto di saltarlo,
  /// mostra il dialogo con la scelta: scarica ora o salta.
  Future<void> _ensureDrunetModelAtStartup() async {
    if (!mounted) return;
    // Il check dipendenze potrebbe non essere ancora completo: se il file non
    // è disponibile, rimanda il controllo al completamento del future.
    final status = await widget.dependencyStatus;
    if (!mounted) return;
    if (status['available'] != true) return;

    final prefs = _prefs;
    if (prefs.getBool(ModelsManagerService.prefsKeyDRUNetSkipped) == true) return;

    final ctx = _dialogContext;
    if (ctx == null) return;

    final settings = Provider.of<SettingsProvider>(ctx, listen: false);
    final modelsDir =
        settings.modelsDirectory.isEmpty ? null : settings.modelsDirectory;

    final ready =
        await ModelsManagerService.isDRUNetModelReady(modelsDirectory: modelsDir);
    if (!mounted) return;
    if (ready) return;

    await showDialog<bool>(
      context: ctx,
      barrierDismissible: false,
      builder: (context) => const ModelsDownloadDialog(),
    );
  }
  
  Future<void> _showLanguageSelectionDialog() async {
    final ctx = _dialogContext;
    if (!mounted || ctx == null) return;

    final prefs = _prefs;
    String? selectedLanguage;
    
    await showDialog(
      context: ctx,
      barrierDismissible: false,
      builder: (dialogContext) {
        final languageProvider = Provider.of<LanguageProvider>(dialogContext, listen: false);
        final currentLang = languageProvider.currentLocale.languageCode;
        selectedLanguage = currentLang;
        
        return StatefulBuilder(
          builder: (context, setState) => AlertDialog(
            title: const Text('Select Language / Seleziona Lingua'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    'Please select your preferred language.\nPer favore seleziona la tua lingua preferita.',
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 20),
                  RadioGroup<String>(
                    groupValue: selectedLanguage,
                    onChanged: (String? value) {
                      if (value != null) {
                        setState(() {
                          selectedLanguage = value;
                        });
                      }
                    },
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ...['en', 'it', 'fr', 'de', 'es', 'pt'].map((langCode) {
                          final langName = SettingsProvider.getLanguageName(langCode);
                          return ListTile(
                            title: Text(langName),
                            leading: Radio<String>(value: langCode),
                          );
                        }).toList(),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () async {
                  if (selectedLanguage != null && selectedLanguage != currentLang) {
                    await languageProvider.setLanguage(selectedLanguage!);
                    await prefs.setBool('language_selected', true);
                  } else {
                    await prefs.setBool('language_selected', true);
                  }
                  if (context.mounted) {
                    Navigator.of(context).pop();
                    if (mounted) {
                      Navigator.of(context).pushReplacement(
                        MaterialPageRoute(
                          builder: (context) => VideoConverterApp(
                            dependencyStatus: widget.dependencyStatus,
                            initialFiles: widget.initialFiles,
                            prefs: _prefs,
                          ),
                        ),
                      );
                    }
                  }
                },
                child: const Text('OK'),
              ),
            ],
          ),
        );
      },
    );
  }
  
  @override
  Widget build(BuildContext context) {
    final settingsProvider = context.watch<SettingsProvider>();
    final languageProvider = context.watch<LanguageProvider>();

    return MaterialApp(
      navigatorKey: _navigatorKey,
      title: 'FE MEDIA CONVERTER',
      debugShowCheckedModeBanner: false,
      theme: _buildLightTheme(),
      darkTheme: _buildDarkTheme(),
      themeMode: settingsProvider.themeMode,

      locale: languageProvider.currentLocale,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: const [
        Locale('en', ''),
        Locale('it', ''),
        Locale('fr', ''),
        Locale('de', ''),
        Locale('es', ''),
        Locale('pt', ''),
      ],

      home: _dependencyStatus == null
          // Splash leggero mentre il check dipendenze conclude in background:
          // l'avvio non resta più bloccato su I/O sequenziale.
          ? const _StartupSplash()
          : _dependencyStatus!['available'] == true
              ? HomeScreen(initialFiles: widget.initialFiles)
              : DependencyCheckScreen(
                  dependencyStatus: _dependencyStatus!,
                  onRetry: () async {
                    final status = await DependencyChecker.checkDependencies();
                    if (!mounted) return;
                    setState(() => _dependencyStatus = status);
                  },
                ),
    );
  }

  ThemeData _buildLightTheme() {
    final lightColorScheme = ColorScheme.fromSeed(
      seedColor: Colors.blue,
      brightness: Brightness.light,
    );

    return ThemeData(
      colorScheme: lightColorScheme,
      useMaterial3: true,
      cardTheme: CardThemeData(
        elevation: 2,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: Colors.grey.shade200,
        selectedColor: Colors.blue.shade300,
        labelStyle: const TextStyle(
          color: Colors.black87,
          fontWeight: FontWeight.w500,
        ),
        checkmarkColor: Colors.white,
      ),
    );
  }

  ThemeData _buildDarkTheme() {
    final darkColorScheme = ColorScheme.fromSeed(
      seedColor: Colors.blue,
      brightness: Brightness.dark,
    );

    final cardColor = Colors.grey[850]!;
    final scaffoldColor = Colors.grey[900]!;

    return ThemeData(
      colorScheme: darkColorScheme.copyWith(
        surface: cardColor,
        surfaceContainerHighest: Colors.grey[800]!,
        onSurface: Colors.white,
        onSurfaceVariant: Colors.grey[300]!,
        primary: Colors.blue[400]!,
        onPrimary: Colors.white,
        secondary: Colors.blue[300]!,
        onSecondary: Colors.white,
        error: Colors.red[400]!,
        onError: Colors.white,
      ),
      useMaterial3: true,

      cardColor: cardColor,
      scaffoldBackgroundColor: scaffoldColor,

      cardTheme: CardThemeData(
        elevation: 2,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        color: cardColor,
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: scaffoldColor,
        foregroundColor: Colors.white,
        elevation: 0,
        titleTextStyle: const TextStyle(
          color: Colors.white,
          fontSize: 20,
          fontWeight: FontWeight.bold,
        ),
        iconTheme: const IconThemeData(color: Colors.white),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: Colors.grey[800],
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        titleTextStyle: const TextStyle(
          color: Colors.white,
          fontSize: 20,
          fontWeight: FontWeight.bold,
        ),
        contentTextStyle: TextStyle(
          color: Colors.grey[200],
          fontSize: 14,
        ),
      ),
      listTileTheme: ListTileThemeData(
        iconColor: Colors.grey[200],
        textColor: Colors.white,
        titleTextStyle: const TextStyle(
          color: Colors.white,
          fontSize: 16,
        ),
        subtitleTextStyle: TextStyle(
          color: Colors.grey[300],
          fontSize: 14,
        ),
      ),
      sliderTheme: SliderThemeData(
        activeTrackColor: Colors.blue[400]!,
        inactiveTrackColor: Colors.grey[600]!,
        thumbColor: Colors.blue[400]!,
        overlayColor: Colors.blue[400]!.withValues(alpha: 0.2),
        valueIndicatorColor: Colors.blue[400]!,
        valueIndicatorTextStyle: const TextStyle(
          color: Colors.white,
          fontWeight: FontWeight.bold,
        ),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.all(Colors.white),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return Colors.blue[400];
          }
          return Colors.grey[700];
        }),
      ),
      textTheme: TextTheme(
        bodyLarge: const TextStyle(color: Colors.white),
        bodyMedium: const TextStyle(color: Colors.white),
        bodySmall: TextStyle(color: Colors.grey[300]),
        titleLarge: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
        titleMedium: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
        titleSmall: const TextStyle(color: Colors.white),
        labelLarge: const TextStyle(color: Colors.white),
        labelMedium: const TextStyle(color: Colors.white),
        labelSmall: TextStyle(color: Colors.grey[300]),
      ),

      chipTheme: ChipThemeData(
        backgroundColor: Colors.grey[700],
        selectedColor: Colors.blue[600]!,
        disabledColor: Colors.grey[800]!,
        labelStyle: const TextStyle(
          color: Colors.white,
          fontWeight: FontWeight.w500,
        ),
        secondaryLabelStyle: const TextStyle(
          color: Colors.white,
          fontWeight: FontWeight.w500,
        ),
        checkmarkColor: Colors.white,
        deleteIconColor: Colors.grey[300]!,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      ),
      
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          foregroundColor: Colors.white,
          backgroundColor: Colors.blue[600]!,
          textStyle: const TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.bold,
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: Colors.blue[300]!,
          textStyle: const TextStyle(
            fontWeight: FontWeight.w500,
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: Colors.white,
          side: BorderSide(color: Colors.grey[600]!),
          textStyle: const TextStyle(
            color: Colors.white,
          ),
        ),
      ),
    );
  }
}

/// Splash minimale mostrato mentre il check delle dipendenze (FFmpeg, GPU…)
/// conclude in background — l'avvio non resta più bloccato su I/O sequenziale.
class _StartupSplash extends StatelessWidget {
  const _StartupSplash();

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      backgroundColor: isDark ? Colors.grey[900] : Colors.white,
      body: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const SizedBox(
              width: 32,
              height: 32,
              child: CircularProgressIndicator(strokeWidth: 2.5),
            ),
            const SizedBox(height: 16),
            Text(
              'FE MEDIA CONVERTER',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: isDark ? Colors.grey[200] : Colors.grey[800],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
