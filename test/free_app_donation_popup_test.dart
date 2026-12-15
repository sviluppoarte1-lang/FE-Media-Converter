import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:provider/provider.dart';
import 'package:video_converter_pro/l10n/app_localizations.dart';
import 'package:video_converter_pro/providers/conversion_provider.dart';
import 'package:video_converter_pro/providers/language_provider.dart';
import 'package:video_converter_pro/providers/settings_provider.dart';
import 'package:video_converter_pro/screens/home_screen.dart';

/// Verifica che all'avvio della schermata principale appaia un piccolo
/// promemoria sulla gratuità dell'app, chiudibile a mano (azione "Close")
/// e comunque automatico dopo 5 secondi.
Widget _host(SharedPreferences prefs) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider(create: (_) => SettingsProvider(prefs)),
      ChangeNotifierProvider(create: (_) => ConversionProvider()),
      ChangeNotifierProvider(create: (_) => LanguageProvider(prefs)),
    ],
    child: MaterialApp(
      localizationsDelegates: const [
        AppLocalizations.delegate,
      ],
      supportedLocales: const [Locale('en')],
      home: HomeScreen(),
    ),
  );
}

void main() {
  late SharedPreferences prefs;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
  });

  // Viewport ampio: la schermata principale ha un layout fisso che nel
  // viewport di test di default (800x600) va in overflow.
  void useLargeViewport(WidgetTester tester) {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
  }

  testWidgets('popup donazione compare all\'avvio e si chiude con Close',
      (tester) async {
    useLargeViewport(tester);
    await tester.pumpWidget(_host(prefs));
    await tester.pumpAndSettle(); // frame iniziale + post-frame callback.

    final snackBar = find.byType(SnackBar);
    expect(snackBar, findsOneWidget);
    expect(find.textContaining('This app is free'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // Chiusura manuale tramite l'azione "Close".
    await tester.tap(find.widgetWithText(TextButton, 'Close'));
    await tester.pumpAndSettle();
    expect(snackBar, findsNothing);
  });

  testWidgets('popup donazione dura 5 secondi (auto-dismiss)',
      (tester) async {
    useLargeViewport(tester);
    await tester.pumpWidget(_host(prefs));
    await tester.pumpAndSettle(); // frame iniziale + post-frame callback.

    final snackBar = tester.widget<SnackBar>(find.byType(SnackBar));
    expect(snackBar.duration, const Duration(seconds: 5));
    expect(find.textContaining('This app is free'), findsOneWidget);
  });
}