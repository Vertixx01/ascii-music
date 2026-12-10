import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:window_manager/window_manager.dart';

import '../app/controller.dart';
import '../app/downloads.dart';
import '../art/ascii_view.dart';
import '../core/lyrics.dart';
import '../core/theme_pack.dart';
import '../services/files.dart' as files;
import '../services/paths.dart';
import '../services/spotify_plugin.dart';
import 'bar.dart';
import 'keys.dart';
import 'lyrics_view.dart';
import 'panels/about.dart';
import 'panels/connections.dart';
import 'panels/equalizer.dart';
import 'panels/help.dart';
import 'panels/library.dart';
import 'panels/menu.dart';
import 'panels/online.dart';
import 'panels/playlists.dart';
import 'panels/plugins.dart';
import 'panels/spotify.dart';
import 'panels/themes.dart';
import 'panels/tour.dart';
import 'queue_panel.dart';
import 'spotify_webview.dart';
import 'theme.dart';
import 'widgets.dart';

/// Ticks once per drawn frame while playback or recording is active.
class _Frame extends ChangeNotifier {
  void tick() => notifyListeners();
}

class Screen extends StatefulWidget {
  const Screen(this.app, {super.key});
  final AppController app;

  @override
  State<Screen> createState() => _ScreenState();
}

class _ScreenState extends State<Screen> with SingleTickerProviderStateMixin, WindowListener {
  late final Ticker _ticker;
  final _frame = _Frame();
  Duration _last = Duration.zero;
  late final AppLifecycleListener _lifecycle;
  bool _wasActive = false;

  AppController get app => widget.app;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_tick)..start();
    _lifecycle = AppLifecycleListener(onPause: app.persist, onDetach: app.persist, onHide: app.persist);
    if (isDesktop) {
      windowManager.addListener(this);
      unawaited(windowManager.setPreventClose(true));
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    _lifecycle.dispose();
    if (isDesktop) windowManager.removeListener(this);
    _frame.dispose();
    super.dispose();
  }

  /// Saves where playback is before the window goes.
  @override
  void onWindowClose() async {
    app.persist();
    await windowManager.setPreventClose(false);
    await windowManager.close();
  }

  void _tick(Duration elapsed) {
    final dt = math.min(0.1, (elapsed - _last).inMicroseconds / 1e6);
    _last = elapsed;
    final active = app.player.playing || app.recorder.active;
    if (app.recorder.active) app.view.redraw();
    app.view.render(app.player.levels(), dt, bassDb: app.player.bassDb);
    if (active || _wasActive || app.view.kick > 0.01) {
      _frame.tick();
    }
    _wasActive = active;
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    final key = Keypress.from(event);
    if (key == null) return KeyEventResult.ignored;
    if (!HardwareKeyboard.instance.isControlPressed && !HardwareKeyboard.instance.isMetaPressed && Keypress.modified) {
      return KeyEventResult.ignored;
    }
    if (app.handleKey(key)) return KeyEventResult.handled;
    final typing = FocusManager.instance.primaryFocus != app.rootFocus;
    return typing ? KeyEventResult.ignored : KeyEventResult.handled;
  }

  /// Android's back gesture closes what is open, then leaves.
  void _back() {
    if (app.mobileWebRequest.value != null) {
      app.mobileWebRequest.value?.completer.complete(null);
      app.mobileWebRequest.value = null;
    } else if (app.anyPanelOpen) {
      app.closePanels();
    } else if (app.queueOpen) {
      app.toggleQueue(false);
    } else if (app.cinema) {
      app.toggleCinema();
    } else if (app.lyricsOpen) {
      app.toggleLyrics(false);
    } else if (app.ambient) {
      app.toggleAmbient();
    } else if (app.mini) {
      app.toggleMini();
    } else {
      unawaited(SystemNavigator.pop());
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: app,
      builder: (context, _) {
        final pack = ThemeRegistry.byId(app.settings.theme);
        if (Ui.colors != pack.colors || Ui.borders != pack.borders) {
          Ui.applyTheme(pack);
        }
        final accent = pack.colors.accent;
        return Palette(
          accent: accent,
          colors: pack.colors,
          borders: pack.borders,
          hazy: app.settings.look == 'hazy',
          child: PopScope(
            canPop: false,
            onPopInvokedWithResult: (didPop, _) {
              if (!didPop) _back();
            },
            child: Focus(
              focusNode: app.rootFocus,
              autofocus: true,
              onKeyEvent: _onKey,
              child: DropTarget(
                enable: isDesktop,
                onDragEntered: (_) {
                  app.dragOver = true;
                  app.changed();
                },
                onDragExited: (_) {
                  app.dragOver = false;
                  app.changed();
                },
                onDragDone: (details) async {
                  app.dragOver = false;
                  app.changed();
                  final paths = [for (final file in details.files) file.path];
                  await app.addPaths(await files.expandPaths(paths), playExisting: true);
                },
                child: Container(
                  color: pack.colors.bg,
                  child: SafeArea(
                    child: MouseRegion(
                      onHover: (_) => app.pointerMoved(),
                      child: LayoutBuilder(builder: (context, constraints) => _layout(context, constraints.biggest)),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _layout(BuildContext context, Size size) {
    final c = Palette.of(context).colors;
    final hazy = app.settings.look == 'hazy';
    final cinema = app.cinema;
    final ambient = app.ambient;
    final mini = app.mini;
    final barH = mini ? Ui.miniBarH : Ui.barH;
    final full = ambient || cinema;
    // On mobile phones, omit the desktop window chrome unless sleep timer text needs showing.
    final top = isDesktop ? Ui.titleH : (app.sleepText.isNotEmpty ? Ui.row + 4 : 0.0);
    final children = <Widget>[];

    if (cinema || hazy) children.add(Positioned.fill(child: _Backdrop(app, _frame)));

    Rect artRect;
    var cineNarrow = false;
    if (cinema) {
      cineNarrow = size.width + 4 < 760;
      final side = cineNarrow ? math.min(size.width * 0.56, size.height * 0.3) : math.min(size.width * 0.4, size.height - top - 150);
      final left = cineNarrow ? size.width / 2 - side / 2 : size.width * 0.25 - side / 2;
      final artTop = cineNarrow ? top + 10 : size.height / 2 - side / 2 - 40;
      artRect = Rect.fromLTWH(left, artTop, math.max(1, side), math.max(1, side));
    } else if (ambient) {
      artRect = Offset.zero & size;
    } else {
      artRect = Rect.fromLTRB(0, top, size.width, math.max(top + 1, size.height - barH));
    }
    children.add(Positioned.fromRect(
      rect: artRect,
      child: Listener(
        onPointerSignal: (event) => wheelVolume(event, app),
        child: GestureDetector(
          onDoubleTap: isDesktop ? app.toggleMini : null,
          child: Container(
            foregroundDecoration: cinema ? BoxDecoration(border: Border.all(color: c.rule)) : null,
            child: Stack(fit: StackFit.expand, children: [
              _Art(app),
              if (app.dragOver) const Padding(padding: EdgeInsets.all(6), child: _DashedBorder()),
            ]),
          ),
        ),
      ),
    ));

    if (!full && !app.lyricsOpen) {
      children.add(Positioned(top: top, right: 0, child: _Clock(app, _frame)));
    }
    if (cinema) {
      children.add(Positioned(
        left: artRect.left,
        top: artRect.bottom + 10,
        width: artRect.width,
        child: _CineInfo(app, _frame),
      ));
    } else if (app.showEmpty) {
      if (!ambient) children.add(Positioned(left: 0, bottom: barH, child: _Empty(app, size.width)));
    } else {
      children.add(Positioned(left: 0, bottom: ambient ? 0 : barH, child: _Hud(app, _frame, size.width)));
    }

    if (app.lyricsOpen) {
      final style = cinema ? (cineNarrow ? LyricsStyle.cinemaNarrow : LyricsStyle.cinema) : LyricsStyle.normal;
      final Rect rect;
      if (cinema && cineNarrow) {
        rect = Rect.fromLTRB(0, top + artRect.height + 96, size.width, size.height);
      } else if (cinema) {
        rect = Rect.fromLTRB(size.width / 2, top, size.width, size.height);
      } else if (ambient) {
        rect = Offset.zero & size;
      } else {
        rect = Rect.fromLTRB(0, top, size.width, size.height - barH);
      }
      final view = LyricsView(
        lyrics: app.lyrics,
        version: app.lyricsVersion,
        emptyMessage: app.lyricsMissing,
        time: () => app.player.time + app.settings.lyricOffset,
        kick: () => app.view.kick,
        onSeek: (seconds) => app.player.seek(seconds - app.settings.lyricOffset),
        playing: () => app.player.playing,
        style: style,
      );
      children.add(Positioned.fromRect(
        rect: rect,
        child: cinema ? view : Container(color: c.bg.withValues(alpha: hazy ? 0.55 : 0.72), child: view),
      ));
      final kind = app.lyricsKindLabel;
      if (!cinema && kind.isNotEmpty) {
        children.add(Positioned(
          top: top,
          left: 0,
          child: Glass(padding: EdgeInsets.fromLTRB(Ui.pad, 3, 1.5 * Ui.ch, 6), child: Txt(kind, color: c.dim)),
        ));
      }
    }

    if (app.queueOpen && !mini) {
      children.add(Positioned(
        top: top,
        right: 0,
        bottom: barH,
        width: math.min(52 * Ui.ch, size.width * 0.88),
        child: QueuePanel(app),
      ));
    }

    if (top > 0) {
      children.add(Positioned(left: 0, right: 0, top: 0, height: top, child: _TitleBar(app)));
    }

    final panel = _panel();
    if (panel != null) {
      children.add(Positioned(
        left: 0,
        right: 0,
        top: full ? 0 : top,
        bottom: full ? 0 : barH,
        child: OverlayArea(onClose: app.closePanels, child: panel),
      ));
    }

    final bar = Listener(onPointerSignal: (event) => wheelVolume(event, app), child: Bar(app: app, frame: _frame));
    children.add(Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      height: barH,
      child: full
          ? AnimatedSlide(
              offset: app.peek || isMobile ? Offset.zero : const Offset(0, 1),
              duration: const Duration(milliseconds: 250),
              child: bar,
            )
          : bar,
    ));

    // Scoped download progress bar: only rebuilds on download events.
    children.add(ListenableBuilder(
      listenable: app.downloads,
      builder: (context, _) {
        final download = app.download;
        if (download == null || app.mini) return const SizedBox.shrink();
        final clockShown = !full && !app.lyricsOpen && app.currentItem != null;
        return Positioned(
          top: top + (clockShown ? Ui.row + 9 : 0) + 6,
          right: Ui.pad,
          child: DownloadBar(download, onDismiss: app.dismissDownload, width: math.min(38 * Ui.ch, size.width - 2 * Ui.pad)),
        );
      },
    ));

    // Scoped toast notification: only rebuilds when toast text changes.
    children.add(ValueListenableBuilder<String>(
      valueListenable: app.toastNotifier,
      builder: (context, toastText, _) {
        if (toastText.isEmpty) return const SizedBox.shrink();
        return Positioned(
          top: top,
          left: 0,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: math.max(0, size.width - 14 * Ui.ch)),
            child: Container(
              color: Palette.of(context).accent,
              padding: EdgeInsets.fromLTRB(Ui.pad, 3, 1.5 * Ui.ch, 3),
              child: Txt(toastText, color: c.bg),
            ),
          ),
        );
      },
    ));

    // Mobile WebView login sheet (used by Spotify plugin on Android/iOS).
    children.add(ValueListenableBuilder<SpotifyMobileWebRequest?>(
      valueListenable: app.mobileWebRequest,
      builder: (context, req, _) => req == null ? const SizedBox.shrink() : Positioned.fill(child: SpotifyWebViewOverlay(request: req)),
    ));

    return Stack(clipBehavior: Clip.hardEdge, children: children);
  }

  Widget? _panel() {
    if (app.help.isOpen) return HelpBox(app.help);
    if (app.tour.isOpen) return TourBox(app.tour);
    if (app.about.isOpen) return AboutBox(app.about);
    if (app.onlinePanel.isOpen) return OnlineBox(app.onlinePanel);
    if (app.equalizer.isOpen) return EqualizerBox(app.equalizer);
    if (app.playlists.isOpen) return PlaylistsBox(app.playlists);
    if (app.library.isOpen) return LibraryBox(app.library);
    if (app.connections.isOpen) return ConnectionsBox(app.connections);
    if (app.themes.isOpen) return ThemesBox(app.themes);
    if (app.pluginsPanel.isOpen) return PluginsBox(app.pluginsPanel);
    if (app.spotifyPanel.isOpen) return SpotifyBox(app.spotifyPanel);
    if (app.settingsMenu.isOpen) return MenuBox(app.settingsMenu);
    if (app.menu.isOpen) return MenuBox(app.menu);
    return null;
  }
}

/// The art, drawn into a repaint boundary so it can be saved and recorded.
class _Art extends StatelessWidget {
  const _Art(this.app);
  final AppController app;

  @override
  Widget build(BuildContext context) {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return LayoutBuilder(builder: (context, constraints) {
      app.view.resize(constraints.biggest, dpr);
      return RepaintBoundary(
        key: app.artKey,
        child: CustomPaint(painter: AsciiPainter(app.view), size: constraints.biggest, isComplex: true, willChange: true),
      );
    });
  }
}

class _DashedBorder extends StatelessWidget {
  const _DashedBorder();

  @override
  Widget build(BuildContext context) => CustomPaint(painter: _Dashes(Palette.of(context).accent));
}

class _Dashes extends CustomPainter {
  _Dashes(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1;
    void line(Offset from, Offset to) {
      final length = (to - from).distance;
      final dir = (to - from) / length;
      for (var at = 0.0; at < length; at += 6) {
        canvas.drawLine(from + dir * at, from + dir * math.min(length, at + 3), paint);
      }
    }

    final r = (Offset.zero & size).deflate(0.5);
    line(r.topLeft, r.topRight);
    line(r.topRight, r.bottomRight);
    line(r.bottomRight, r.bottomLeft);
    line(r.bottomLeft, r.topLeft);
  }

  @override
  bool shouldRepaint(_Dashes oldDelegate) => oldDelegate.color != color;
}

/// The queue thumbnail of what is playing, blown up and blurred, over a wash of the accent.
class _Backdrop extends StatelessWidget {
  const _Backdrop(this.app, this.frame);
  final AppController app;
  final Listenable frame;

  @override
  Widget build(BuildContext context) {
    final palette = Palette.of(context);
    final c = palette.colors;
    return ListenableBuilder(
      listenable: app.thumbNotifier,
      builder: (context, _) {
        final item = app.currentItem;
        final thumb = item == null ? null : app.thumbs[item.path];
        return LayoutBuilder(builder: (context, constraints) {
          final size = constraints.biggest;
          return Stack(fit: StackFit.expand, children: [
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  center: const Alignment(-0.4, -0.2),
                  radius: 0.7 * math.sqrt(size.width * size.width + size.height * size.height) / math.min(size.width, size.height).clamp(1, double.infinity),
                  colors: [palette.tint, c.bg],
                ),
              ),
            ),
            if (thumb != null)
              Positioned(
                left: -size.width * 0.15,
                top: -size.height * 0.15,
                width: size.width * 1.3,
                height: size.height * 1.3,
                child: ImageFiltered(
                  imageFilter: ui.ImageFilter.compose(
                    outer: ui.ImageFilter.blur(sigmaX: 35, sigmaY: 35, tileMode: TileMode.clamp),
                    inner: const ColorFilter.matrix(_saturate16),
                  ),
                  child: RawImage(image: thumb, fit: BoxFit.cover, filterQuality: FilterQuality.medium),
                ),
              ),
            ListenableBuilder(
              listenable: frame,
              builder: (context, _) => ColoredBox(color: c.bg.withValues(alpha: (0.6 - 0.14 * app.view.kick).clamp(0, 1))),
            ),
          ]);
        });
      },
    );
  }
}

const _saturate16 = <double>[
  1.4425, -0.4292, -0.0432, 0, 0, //
  -0.1275, 1.1708, -0.0432, 0, 0, //
  -0.1275, -0.4292, 1.5568, 0, 0, //
  0, 0, 0, 1, 0,
];

/// The title bar: app name, what is playing, the sleep timer, and the window's own buttons.
class _TitleBar extends StatelessWidget {
  const _TitleBar(this.app);
  final AppController app;

  @override
  Widget build(BuildContext context) {
    final palette = Palette.of(context);
    final c = palette.colors;
    final hidden = app.ambient;
    final clear = app.ambient || app.cinema;
    final showTrack = isDesktop && !app.cinema && !app.mini && !app.showEmpty && !app.trackTitle.startsWith('! ');
    final mac = Platform.isMacOS;
    final ownButtons = isDesktop && !mac;
    final text = hidden
        ? const SizedBox.shrink()
        : Row(children: [
            if (isDesktop) Txt('ascii-music', color: c.dim, ellipsis: false, height: Ui.titleH),
            if (showTrack) ...[SizedBox(width: 2 * Ui.ch), Flexible(child: Txt(app.trackTitle, height: Ui.titleH))],
            if (app.sleepText.isNotEmpty) ...[SizedBox(width: isDesktop ? 2 * Ui.ch : 0), Txt(app.sleepText, color: c.dim, ellipsis: false, height: Ui.titleH)],
            if (app.pinned) ...[
              SizedBox(width: 2 * Ui.ch),
              Container(
                color: palette.accent,
                padding: EdgeInsets.symmetric(horizontal: Ui.ch),
                child: Txt('on top', color: c.bg, ellipsis: false),
              ),
            ],
          ]);
    Widget bar = Padding(
      padding: EdgeInsets.only(left: mac ? 78 : Ui.pad, right: Ui.ch),
      child: text,
    );
    if (isDesktop) bar = DragToMoveArea(child: bar);
    final content = Row(children: [Expanded(child: bar), if (ownButtons) _WindowButtons()]);
    if (clear) return content;
    return Glass(glass: 0.35, child: content);
  }
}

class _WindowButtons extends StatelessWidget {
  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        _WindowButton('─', () => windowManager.minimize()),
        _WindowButton('□', () async {
          if (await windowManager.isMaximized()) {
            await windowManager.unmaximize();
          } else {
            await windowManager.maximize();
          }
        }),
        _WindowButton('✕', () => windowManager.close(), danger: true),
      ]);
}

class _WindowButton extends StatefulWidget {
  const _WindowButton(this.glyph, this.onTap, {this.danger = false});
  final String glyph;
  final VoidCallback onTap;
  final bool danger;

  @override
  State<_WindowButton> createState() => _WindowButtonState();
}

class _WindowButtonState extends State<_WindowButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final c = Palette.of(context).colors;
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: Container(
          width: 46,
          height: Ui.titleH,
          alignment: Alignment.center,
          color: _hovered ? (widget.danger ? const Color(0xffc42b1c) : c.hover) : null,
          child: Txt(widget.glyph, color: _hovered ? c.bright : c.dim, ellipsis: false),
        ),
      ),
    );
  }
}

/// The download notice: the playlist's name, a count, a bar, and the track that just finished.
class DownloadBar extends StatelessWidget {
  const DownloadBar(this.progress, {super.key, required this.onDismiss, required this.width});
  final DownloadProgress progress;
  final VoidCallback onDismiss;
  final double width;

  @override
  Widget build(BuildContext context) {
    final palette = Palette.of(context);
    final c = palette.colors;
    final accent = palette.accent;
    final d = progress;
    final count = '${d.done} / ${d.total}';
    final line = d.finished
        ? (d.stopping ? 'stopped' : 'done') + (d.failed > 0 ? ', ${d.failed} could not be fetched' : '')
        : d.stopping
            ? 'stopping after the tracks in flight…'
            : (d.last.isNotEmpty ? d.last : 'starting…');
    return SizedBox(
      width: width,
      child: Glass(
        border: Border.all(color: d.finished ? accent : c.rule),
        padding: EdgeInsets.fromLTRB(1.5 * Ui.ch, 5, Ui.ch, 7),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          Row(children: [
            Txt(d.finished ? 'downloaded ' : 'downloading ', color: c.dim),
            Expanded(child: Txt(d.name, color: c.bright)),
            SizedBox(width: Ui.ch),
            Txt(count, color: accent, ellipsis: false),
            Hover(
              onTap: onDismiss,
              marker: false,
              padding: EdgeInsets.symmetric(horizontal: Ui.ch * 0.75),
              child: Txt('×', color: c.dim, ellipsis: false),
            ),
          ]),
          const SizedBox(height: 4),
          Container(
            height: 3,
            color: c.rule,
            alignment: Alignment.centerLeft,
            child: FractionallySizedBox(widthFactor: d.fraction.clamp(0.0, 1.0), heightFactor: 1, child: ColoredBox(color: accent)),
          ),
          const SizedBox(height: 4),
          Txt(line, color: d.finished ? c.fg : c.dim),
        ]),
      ),
    );
  }
}

class _Clock extends StatelessWidget {
  const _Clock(this.app, this.frame);
  final AppController app;
  final Listenable frame;

  @override
  Widget build(BuildContext context) {
    final palette = Palette.of(context);
    final accent = palette.accent;
    final c = palette.colors;
    return ListenableBuilder(
      listenable: frame,
      builder: (context, _) {
        final recording = app.recorder.active;
        final text = recording
            ? 'rec ${clockTime(app.recorder.elapsed)}'
            : app.currentItem != null
                ? 't ${app.player.time.toStringAsFixed(2).padLeft(5, '0')}s'
                : '';
        if (text.isEmpty || app.mini) return const SizedBox.shrink();
        final padding = EdgeInsets.fromLTRB(1.5 * Ui.ch, 3, Ui.pad, 6);
        final label = Txt(text, color: recording ? c.bg : accent, ellipsis: false);
        if (recording) return Container(color: accent, padding: padding, child: label);
        return Glass(padding: padding, child: label);
      },
    );
  }
}

String _thousands(int value) {
  final digits = '$value';
  final out = StringBuffer();
  for (var n = 0; n < digits.length; n++) {
    if (n > 0 && (digits.length - n) % 3 == 0) out.write(',');
    out.write(digits[n]);
  }
  return out.toString();
}

/// Bottom left over the art: what is playing, the current lyric line, and the glyph count.
class _Hud extends StatelessWidget {
  const _Hud(this.app, this.frame, this.width);
  final AppController app;
  final Listenable frame;
  final double width;

  @override
  Widget build(BuildContext context) {
    final c = Palette.of(context).colors;
    final ambient = app.ambient;
    final mini = app.mini;
    final info = app.settings.showInfo;
    final shadows = ambient ? [Shadow(color: c.bg, blurRadius: 6), Shadow(color: c.bg, blurRadius: 2)] : null;
    Widget line(String text, Color color) => Txt(text, color: color, shadows: shadows);

    final body = ListenableBuilder(
      listenable: Listenable.merge([frame, app.player.decoding]),
      builder: (context, _) {
        final lyrics = app.lyrics;
        var prev = '';
        var now = '';
        if (lyrics.synced) {
          final at = lineAt(lyrics.lines, (line) => line.time, app.player.time + app.settings.lyricOffset);
          if (at > 0) prev = lyrics.lines[at - 1].text;
          if (at >= 0) now = lyrics.lines[at].text;
        }
        final showLyrics = info && !app.lyricsOpen && (now.isNotEmpty || (prev.isNotEmpty && !mini));
        final decoding = app.player.decoding.value;
        return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          if (app.trackTitle.isNotEmpty) line(decoding ? '${app.trackTitle} (decoding…)' : app.trackTitle, c.bright),
          if (info && !mini && app.artistLine.isNotEmpty) line(app.artistLine, c.dim),
          if (showLyrics) ...[
            if (!mini) const SizedBox(height: 9),
            if (!mini && prev.isNotEmpty) line(prev, c.dim),
            if (now.isNotEmpty) line(now, c.bright),
          ],
          if (info && !mini && !ambient && !app.lyricsOpen) ...[
            const SizedBox(height: 9),
            line('letters ${_thousands(app.view.letters)}', c.dim),
            line([app.view.modeLabel, if (app.view.bpm > 0) '${app.view.bpm} bpm'].join('   '), c.dim),
          ],
        ]);
      },
    );
    final maxWidth = mini ? width : math.min(width * 0.8, 72 * Ui.ch);
    final padding = EdgeInsets.fromLTRB(Ui.pad, mini ? 6 : 9, 2 * Ui.ch, mini ? 6 : 9);
    final box = ConstrainedBox(constraints: BoxConstraints(maxWidth: maxWidth), child: Padding(padding: padding, child: body));
    if (ambient) return box;
    return Glass(child: box);
  }
}

/// The empty screen's prompt (with clickable quick actions for touch/mouse).
class _Empty extends StatefulWidget {
  const _Empty(this.app, this.width);
  final AppController app;
  final double width;

  @override
  State<_Empty> createState() => _EmptyState();
}

class _EmptyState extends State<_Empty> {
  Timer? _blinkTimer;
  bool _blink = true;

  @override
  void initState() {
    super.initState();
    _blinkTimer = Timer.periodic(const Duration(milliseconds: 500), (_) {
      if (mounted) setState(() => _blink = !_blink);
    });
  }

  @override
  void dispose() {
    _blinkTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = Palette.of(context);
    final c = palette.colors;
    final accent = palette.accent;
    final app = widget.app;
    final hints = [
      ('f', 'open a folder', () => unawaited(app.openFolder())),
      ('d', 'search online', () => app.onlinePanel.toggle(true)),
      ('j', 'library', () => app.show(app.library.open)),
      ('tab', 'menu', () => app.show(app.menu.open)),
      ('?', 'shortcuts', () => app.show(app.help.open)),
    ];
    final showBlink = _blink || MediaQuery.disableAnimationsOf(context);
    return Glass(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: math.min(widget.width * 0.85, 72 * Ui.ch)),
        child: Padding(
          padding: EdgeInsets.fromLTRB(Ui.pad, 9, 2 * Ui.ch, 9),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            GestureDetector(
              onTap: () => unawaited(app.openFiles()),
              child: Text.rich(
                TextSpan(children: [
                  TextSpan(text: '> ', style: Ui.text(color: accent)),
                  TextSpan(text: isMobile ? 'Tap ' : 'Drop audio files here, or press ', style: Ui.text(color: c.fg)),
                  TextSpan(text: 'o', style: Ui.text(color: c.bright)),
                  TextSpan(text: ' to open them', style: Ui.text(color: c.fg)),
                  TextSpan(text: '_', style: Ui.text(color: showBlink ? accent : const Color(0x00000000))),
                ]),
              ),
            ),
            const SizedBox(height: 9),
            Wrap(spacing: 2 * Ui.ch, runSpacing: 4, children: [for (final (key, what, onTap) in hints) KeyHint(key, what, onTap: onTap)]),
          ]),
        ),
      ),
    );
  }
}

/// Under the framed cover in cinema view: a progress line, the title and the artist.
class _CineInfo extends StatelessWidget {
  const _CineInfo(this.app, this.frame);
  final AppController app;
  final Listenable frame;

  @override
  Widget build(BuildContext context) {
    final c = Palette.of(context).colors;
    return Column(mainAxisSize: MainAxisSize.min, children: [
      ListenableBuilder(
        listenable: frame,
        builder: (context, _) {
          final time = app.player.time;
          final duration = app.player.duration;
          return Row(children: [
            Txt(clockTime(time), color: c.bright, ellipsis: false),
            SizedBox(width: 1.5 * Ui.ch),
            Expanded(child: TextProgress(fraction: duration > 0 ? time / duration : 0, onSeek: (at) => app.player.seek(at * duration))),
            SizedBox(width: 1.5 * Ui.ch),
            Txt(clockTime(duration), color: c.dim, ellipsis: false),
          ]);
        },
      ),
      const SizedBox(height: 8),
      Txt(app.trackTitle, color: c.bright, size: 17, height: 26, align: TextAlign.center),
      Txt(app.artistLine, color: c.dim, align: TextAlign.center),
    ]);
  }
}
