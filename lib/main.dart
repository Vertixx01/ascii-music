import 'dart:async';

import 'package:desktop_webview_window/desktop_webview_window.dart';
import 'package:flutter/widgets.dart';

import 'app/controller.dart';
import 'app/window.dart';
import 'audio/player.dart';
import 'core/settings.dart';
import 'ui/screen.dart';
import 'ui/theme.dart';

/// [args] are files passed in by "Open with" or on the command line; they play straight away.
Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  if (runWebViewTitleBarWidget(args)) return;
  await WindowOps.setUp();
  Ui.measure();
  final store = await Store.open();
  final player = Player(store.loadVolume());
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
        home: DefaultTextStyle(style: Ui.text(), child: Screen(app)),
      );
}
