import 'package:ascii_music/app/controller.dart';
import 'package:ascii_music/app/downloads.dart';
import 'package:ascii_music/audio/player.dart';
import 'package:ascii_music/core/plugin_pack.dart';
import 'package:ascii_music/core/settings.dart';
import 'package:ascii_music/core/theme_pack.dart';
import 'package:ascii_music/ui/keys.dart';
import 'package:ascii_music/ui/panels/menu.dart';
import 'package:ascii_music/ui/panels/plugins.dart';
import 'package:ascii_music/ui/panels/spotify.dart';
import 'package:ascii_music/ui/panels/tour.dart';
import 'package:ascii_music/ui/screen.dart';
import 'package:ascii_music/ui/theme.dart';
import 'package:ascii_music/ui/widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget _wrap(Widget child, {ThemePack? pack}) {
  final p = pack ?? builtInThemes.first;
  return Directionality(
    textDirection: TextDirection.ltr,
    child: Palette(
      accent: p.colors.accent,
      colors: p.colors,
      borders: p.borders,
      hazy: false,
      child: child,
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('DownloadBar renders running, stopping, and done states with visible fill', (tester) async {
    final progress = DownloadProgress('alt', 10)
      ..done = 4
      ..last = 'Song Four';
    var dismissed = false;
    await tester.pumpWidget(_wrap(DownloadBar(progress, onDismiss: () => dismissed = true, width: 300)));
    expect(find.text('downloading '), findsOneWidget);
    expect(find.text('4 / 10'), findsOneWidget);
    expect(find.text('Song Four'), findsOneWidget);
    final fillBox = tester.widget<FractionallySizedBox>(find.byType(FractionallySizedBox));
    expect(fillBox.widthFactor, closeTo(0.4, 0.001));
    expect(tester.getSize(find.byType(FractionallySizedBox)).height, 3);

    progress.stopping = true;
    await tester.pumpWidget(_wrap(DownloadBar(progress, onDismiss: () => dismissed = true, width: 300)));
    expect(find.text('stopping after the tracks in flight…'), findsOneWidget);

    progress.finished = true;
    progress.failed = 1;
    await tester.pumpWidget(_wrap(DownloadBar(progress, onDismiss: () => dismissed = true, width: 300)));
    expect(find.text('downloaded '), findsOneWidget);
    expect(find.text('stopped, 1 could not be fetched'), findsOneWidget);

    await tester.tap(find.text('×'));
    expect(dismissed, isTrue);
  });

  testWidgets('TourBox is navigable using clickable buttons without a keyboard', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final store = await Store.open();
    final app = AppController(store, Player(0.7), [])..initForTest();
    addTearDown(app.dispose);

    app.tour.open();
    await tester.pumpWidget(_wrap(ListenableBuilder(listenable: app.tour, builder: (_, _) => TourBox(app.tour))));
    expect(find.text('Welcome to ascii-music'), findsOneWidget);
    expect(find.text('next'), findsOneWidget);

    await tester.tap(find.text('next'));
    await tester.pump();
    expect(find.text('Where is your music?'), findsOneWidget);

    await tester.tap(find.text('back'));
    await tester.pump();
    expect(find.text('Welcome to ascii-music'), findsOneWidget);
  });

  testWidgets('Palette propagates theme colors immediately on rebuild', (tester) async {
    final green = builtInThemes.firstWhere((t) => t.id == 'green');
    final ice = builtInThemes.firstWhere((t) => t.id == 'ice');

    await tester.pumpWidget(_wrap(const Txt('hello'), pack: green));
    var text = tester.widget<Text>(find.byType(Text));
    expect(text.style?.color, green.colors.fg);

    await tester.pumpWidget(_wrap(const Txt('hello', color: null), pack: ice));
    text = tester.widget<Text>(find.byType(Text));
    expect(text.style?.color, ice.colors.fg);
  });

  testWidgets('SpotifyBox prompts to install plugin when missing, and shows login when enabled', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final store = await Store.open();
    final app = AppController(store, Player(0.7), [])..initForTest();
    addTearDown(() {
      PluginRegistry.setInstalled([]);
      app.dispose();
    });

    PluginRegistry.setInstalled([]);
    await tester.pumpWidget(_wrap(SpotifyBox(app.spotifyPanel)));
    expect(find.text('open plugins'), findsOneWidget);

    PluginRegistry.setInstalled([
      const PluginPack(
        id: 'spotify-library',
        name: 'Spotify Library',
        kind: 'spotify',
        capabilities: ['spotify-webview-auth', 'spotify-playlists'],
      ),
    ]);
    await tester.pumpWidget(_wrap(SpotifyBox(app.spotifyPanel)));
    expect(find.text('log in with spotify'), findsOneWidget);

    await tester.pumpWidget(_wrap(PluginsBox(app.pluginsPanel)));
    expect(find.text('Spotify Library'), findsOneWidget);
  });

  testWidgets('Tab menu opens and closes cleanly on Escape and Tab after refreshPlugins', (tester) async {
    SharedPreferences.setMockInitialValues({});
    PluginRegistry.setInstalled([]);
    addTearDown(() => PluginRegistry.setInstalled([]));
    final store = await Store.open();
    final app = AppController(store, Player(0.7), [])..initForTest();
    addTearDown(app.dispose);
    app.refreshPlugins();

    await tester.pumpWidget(
      WidgetsApp(
        color: const Color(0xFF000000),
        builder: (context, _) => _wrap(
          Focus(
            focusNode: app.rootFocus,
            autofocus: true,
            onKeyEvent: (_, event) {
              final key = Keypress.from(event);
              if (key == null) return KeyEventResult.ignored;
              return app.handleKey(key) ? KeyEventResult.handled : KeyEventResult.ignored;
            },
            child: ListenableBuilder(
              listenable: app,
              builder: (_, _) => Stack(
                children: [
                  const SizedBox.expand(),
                  if (app.menu.isOpen) OverlayArea(onClose: app.closePanels, child: MenuBox(app.menu)),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    expect(find.byType(MenuBox), findsNothing);

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(find.byType(MenuBox), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(find.byType(MenuBox), findsNothing);

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(find.byType(MenuBox), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(find.byType(MenuBox), findsNothing);
  });
}
