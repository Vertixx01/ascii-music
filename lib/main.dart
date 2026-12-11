import 'dart:async';
import 'dart:io';

import 'package:desktop_webview_window/desktop_webview_window.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'app/controller.dart';
import 'app/window.dart';
import 'audio/player.dart';
import 'services/paths.dart';
import 'core/settings.dart';
import 'ui/screen.dart';
import 'ui/theme.dart';

/// [args] are files passed in by "Open with" or on the command line; they play straight away.
Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  if (runWebViewTitleBarWidget(args)) return;
  // In a release build a part that fails to draw leaves a gap, not a grey screen over the player,
  // and stray errors are logged instead of taking the app down.
  if (!kDebugMode) ErrorWidget.builder = (_) => const SizedBox.shrink();
  PlatformDispatcher.instance.onError = (error, stack) {
    debugPrint('ascii-music: $error\n$stack');
    return true;
  };
  // Phones and tablets are driven by touch. ASCII_MUSIC_TOUCH=1 tries the touch layout on a desktop.
  Ui.touch = isMobile || Platform.environment['ASCII_MUSIC_TOUCH'] == '1';
  await WindowOps.setUp();
  if (isMobile) {
    // Draw under the status and navigation bars, in the app's own colours.
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
      statusBarColor: Color(0x00000000),
      statusBarIconBrightness: Brightness.light,
      statusBarBrightness: Brightness.dark,
      systemNavigationBarColor: Color(0x00000000),
      systemNavigationBarIconBrightness: Brightness.light,
      systemNavigationBarContrastEnforced: false,
    ));
  }
  Ui.measure();
  final store = await Store.open();
  // Phones set loudness with their own keys: the app plays at full volume there.
  final player = Player(isMobile ? 1.0 : store.loadVolume());
  await player.init();
  final app = AppController(store, player, args.where((arg) => !arg.startsWith('-')).toList());
  runApp(AsciiMusic(app));
  unawaited(app.start());
}

class AsciiMusic extends StatelessWidget {
  const AsciiMusic(this.app, {super.key});
  final AppController app;

  @override
  Widget build(BuildContext context) => WidgetsApp(
        title: 'ascii-music',
        color: Ui.bg,
        debugShowCheckedModeBanner: false,
        textStyle: Ui.text(),
        pageRouteBuilder: <T>(RouteSettings settings, WidgetBuilder builder) =>
            PageRouteBuilder<T>(settings: settings, pageBuilder: (context, _, _) => builder(context)),
        builder: (context, child) => _TouchScale(child: child!),
        home: DefaultTextStyle(style: Ui.text(), child: Screen(app)),
      );
}

/// On touch screens the whole grid is drawn larger: the same layout, at a size fingers can hit and
/// eyes can read at arm's length. The art is drawn at the real pixel density, so it stays sharp.
class _TouchScale extends StatelessWidget {
  const _TouchScale({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!Ui.touch) return child;
    final media = MediaQuery.of(context);
    // Phones get more; tablets already have room.
    final scale = media.size.shortestSide >= 600 ? 1.15 : 1.3;
    final size = media.size / scale;
    return MediaQuery(
      data: media.copyWith(
        size: size,
        devicePixelRatio: media.devicePixelRatio * scale,
        padding: media.padding / scale,
        viewPadding: media.viewPadding / scale,
        viewInsets: media.viewInsets / scale,
        systemGestureInsets: media.systemGestureInsets / scale,
      ),
      child: FittedBox(fit: BoxFit.fill, alignment: Alignment.topLeft, child: SizedBox.fromSize(size: size, child: child)),
    );
  }
}
