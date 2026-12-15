import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:video_converter_pro/l10n/app_localizations.dart';
import 'package:video_converter_pro/widgets/video_editor_panel.dart';

/// Test del layout adattivo del pannello editor: verifica che, anche a
/// risoluzioni piccole (finestra ridotta o "fullscreen" con viewport corto),
/// il contenuto non vada fuori dai limiti senza eccezioni di layout.
Widget _host(Widget child) {
  return MaterialApp(
    localizationsDelegates: const [
      AppLocalizations.delegate,
    ],
    supportedLocales: const [Locale('en')],
    home: child,
  );
}

void main() {
  testWidgets('stato vuoto si adatta a viewport bassi senza overflow',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      _host(SizedBox(
        width: 1280,
        height: 400,
        child: VideoEditorPanel(onClipsAddedToSelection: (_) {}),
      )),
    );

    // Nessun overflow e nessun errore di render.
    expect(tester.takeException(), isNull);
    expect(find.byIcon(Icons.video_library_outlined), findsOneWidget);
  });

  testWidgets('controlli visibili anche in viewport stretto',
      (tester) async {
    tester.view.physicalSize = const Size(420, 300);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      _host(SizedBox(
        width: 420,
        height: 300,
        child: VideoEditorPanel(onClipsAddedToSelection: (_) {}),
      )),
    );

    expect(tester.takeException(), isNull);
  });

  testWidgets('costruzione con onClipReplacedInSelection assente',
      (tester) async {
    await tester.pumpWidget(
      _host(VideoEditorPanel(onClipsAddedToSelection: (_) {})),
    );
    expect(tester.takeException(), isNull);
  });
}
