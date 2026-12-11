import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import '../core/models.dart';
import '../core/plugin_pack.dart';
import '../core/settings.dart';
import '../core/theme_pack.dart';
import '../services/paths.dart';
import '../services/updater.dart' as updater;
import '../ui/keys.dart';
import '../ui/panels/equalizer.dart';
import '../ui/panels/menu.dart';
import '../ui/theme.dart';
import 'controller.dart';

/// Builds the main menu and settings menu for [app].
(Menu menu, Menu settingsMenu) buildAppMenus(AppController app) {
  final settings = app.settings;
  final menu = Menu('menu', [
    MenuSection('music', [
      MenuItem(label: 'open files…', key: 'o', run: (_) => unawaited(app.openFiles()), close: true),
      MenuItem(label: 'open folder…', key: 'f', run: (_) => unawaited(app.openFolder()), close: true),
      MenuItem(label: 'search online…', key: 'd', run: (_) => app.onlinePanel.toggle(true), close: true),
      if (PluginRegistry.activeForCapability('spotify-playlists') != null)
        MenuItem(label: 'spotify library…', run: (_) => app.show(app.spotifyPanel.open), close: true),
      MenuItem(label: 'library…', key: 'j', run: (_) => app.show(app.library.open), close: true),
      MenuItem(
        label: 'playlists…',
        key: 'u',
        value: () => app.playlists.count > 0 ? '${app.playlists.count}' : '',
        run: (_) => app.show(app.playlists.open),
        close: true,
      ),
      if (!Ui.touch) MenuItem(label: 'show queue', key: 'l', run: (_) => app.toggleQueue(true), close: true),
      MenuItem(label: 'clear queue', run: (_) => app.clearQueue()),
    ]),
    MenuSection('playback', [
      MenuItem(label: 'shuffle', key: 's', value: () => onOff(settings.shuffle), run: (_) => app.toggleShuffle()),
      MenuItem(label: 'repeat', key: 'r', value: () => settings.repeat, run: app.cycleRepeat),
      MenuItem(label: 'equalizer…', key: 'q', value: () => settings.eqPreset, run: (_) => app.show(app.equalizer.open), close: true),
      MenuItem(label: 'sleep timer', key: 'z', value: () => app.sleepLabel, run: app.cycleSleep),
    ]),
    MenuSection('view', [
      MenuItem(label: 'visual mode', key: 'v', value: () => settings.visual, run: app.cycleVisual),
      MenuItem(label: 'colour theme', key: 't', value: () => settings.theme, run: app.cycleTheme),
      MenuItem(label: 'lyrics view', key: 'y', run: (_) => app.toggleLyrics(), close: true),
      MenuItem(label: 'cinema view', key: 'k', run: (_) => app.toggleCinema(), close: true),
      MenuItem(label: 'ambient mode', key: 'b', run: (_) => app.toggleAmbient(), close: true),
      if (isDesktop) MenuItem(label: 'mini mode', key: 'i', run: (_) => app.toggleMini(), close: true),
    ]),
    MenuSection('export', [
      MenuItem(label: 'save art as png…', key: 'e', run: (_) => unawaited(app.exportPng()), close: true),
      MenuItem(label: 'month recap card…', run: (_) => unawaited(app.exportRecap()), close: true),
      MenuItem(label: 'copy art as text', key: 'c', run: (_) => unawaited(app.copyText()), close: true),
      if (isDesktop) MenuItem(label: 'record a clip', key: '.', value: () => '${settings.clipSeconds}s', run: (_) => unawaited(app.toggleRecord()), close: true),
    ]),
    MenuSection('app', [
      MenuItem(label: 'settings…', key: ',', run: (_) => app.show(app.settingsMenu.open), close: true),
      MenuItem(label: 'themes…', key: 'T', value: () => ThemeRegistry.byId(settings.theme).name, run: (_) => app.show(app.themes.open), close: true),
      MenuItem(label: 'plugins…', key: 'P', value: () => '${PluginRegistry.all.length}', run: (_) => app.show(app.pluginsPanel.open), close: true),
      MenuItem(label: 'connections…', value: () => app.connectionsSummary, run: (_) => app.show(app.connections.open), close: true),
      MenuItem(label: 'setup guide…', run: (_) => app.openTour(), close: true),
      MenuItem(label: Ui.touch ? 'gestures' : 'keyboard shortcuts', key: '?', run: (_) => app.show(app.help.open), close: true),
      MenuItem(label: 'about…', run: (_) => app.show(app.about.open), close: true),
    ]),
  ]);

  final settingsMenu = Menu('settings', [
    MenuSection('appearance', [
      MenuItem(label: 'window style', key: 'w', value: () => settings.look, run: app.cycleLook),
      MenuItem(label: 'colour theme', key: 't', value: () => settings.theme, run: app.cycleTheme),
      MenuItem(label: 'visual mode', key: 'v', value: () => settings.visual, run: app.cycleVisual),
      MenuItem(label: 'drawn with', value: () => settings.glyphSet, run: app.cycleGlyphs),
      MenuItem(label: 'effect strength', key: 'x', value: () => settings.intensity, run: app.cycleIntensity),
      MenuItem(label: 'background glow', key: 'g', value: () => onOff(settings.glow), run: (_) => app.toggleGlow()),
      MenuItem(label: 'glyph size', value: () => '${settings.fontPx}px', run: app.changeFont, stepper: true),
      MenuItem(label: 'track info over the art', key: 'h', value: () => onOff(settings.showInfo), run: (_) => app.toggleInfo()),
      if (isDesktop) MenuItem(label: 'always on top', key: 'a', value: () => onOff(settings.alwaysOnTop), run: (_) => app.togglePin()),
    ]),
    MenuSection('playback', [
      MenuItem(
        label: 'speed',
        value: () => '${AppController.trimRate(settings.rate)}x',
        run: (dir) {
          settings.rate = step(rates, settings.rate, dir);
          app.applySettings();
        },
      ),
      MenuItem(label: 'shuffle', key: 's', value: () => onOff(settings.shuffle), run: (_) => app.toggleShuffle()),
      MenuItem(label: 'repeat', key: 'r', value: () => settings.repeat, run: app.cycleRepeat),
      MenuItem(
        label: 'crossfade',
        value: () => settings.crossfade > 0 ? '${settings.crossfade}s' : 'off',
        run: (dir) {
          settings.crossfade = step(crossfades, settings.crossfade, dir);
          app.applySettings();
        },
      ),
      MenuItem(label: 'volume levelling', value: () => settings.levelling, run: app.cycleLevelling),
      MenuItem(label: 'sleep timer', key: 'z', value: () => app.sleepLabel, run: app.cycleSleep),
      MenuItem(
        label: 'equalizer preset',
        value: () => settings.eqPreset,
        run: (dir) {
          stepPreset(settings, dir);
          app.applySettings();
        },
      ),
      MenuItem(
        label: 'resume last track on launch',
        value: () => onOff(settings.resumeOnLaunch),
        run: (_) {
          settings.resumeOnLaunch = !settings.resumeOnLaunch;
          app.applySettings();
        },
      ),
    ]),
    MenuSection('lyrics', [
      MenuItem(
        label: 'timing offset',
        value: () => '${settings.lyricOffset > 0 ? '+' : ''}${settings.lyricOffset.toStringAsFixed(1)}s',
        run: app.changeOffset,
        stepper: true,
      ),
      MenuItem(label: 'find online (lrclib.net)', value: () => onOff(settings.onlineLyrics), run: (_) => app.toggleOnlineLyrics()),
      // iPhones cannot fetch tracks, so the fetch options are for computers and Android.
      if (isDesktop || Platform.isAndroid)
        MenuItem(
          label: 'save lyrics with fetched tracks',
          value: () => onOff(settings.fetchLyrics),
          run: (_) {
            settings.fetchLyrics = !settings.fetchLyrics;
            app.applySettings();
          },
        ),
      MenuItem(label: 'clear online lyrics cache', run: (_) => app.clearLyricsCache()),
    ]),
    MenuSection('folders', [
      MenuItem(label: 'music folder…', value: () => app.folderName(app.folders.music), run: (_) => unawaited(app.chooseMusicFolder())),
      if (isDesktop || Platform.isAndroid) MenuItem(label: 'download folder…', value: () => app.folderName(app.folders.download), run: (_) => unawaited(app.chooseDownloadFolder())),
    ]),
    if (isDesktop || Platform.isAndroid)
      MenuSection('online search', [
        MenuItem(
          label: 'playlist downloads at once',
          value: () => '${settings.parallelFetches}',
          run: (dir) {
            settings.parallelFetches = step(parallelChoices, settings.parallelFetches, dir);
            app.applySettings();
          },
        ),
        MenuItem(
          label: Platform.isAndroid ? 'yt-dlp (online engine)' : 'yt-dlp and ffmpeg',
          value: () => app.installNote.isNotEmpty
              ? 'working…'
              : (app.tools_ == null ? '' : (app.toolsReady ? (Ui.touch ? 'ready, tap to update' : 'ready, enter updates') : (Ui.touch ? 'not set up, tap' : 'missing, enter installs'))),
          run: (_) => unawaited(app.installTools(update: true)),
        ),
      ]),
    MenuSection('updates', [
      MenuItem(label: 'check on launch (github.com)', value: () => onOff(settings.autoUpdate), run: (_) => app.toggleAutoUpdate()),
      MenuItem(
        label: 'check now',
        value: () => updater.updateText(app.update),
        run: (_) => app.update.phase == UpdatePhase.available ? app.openRelease() : unawaited(app.checkForUpdates(true)),
      ),
      MenuItem(label: 'about…', run: (_) => app.show(app.about.open), close: true),
    ]),
    if (isDesktop)
      MenuSection('recording', [
        MenuItem(
          label: 'clip length',
          value: () => '${settings.clipSeconds}s',
          run: (dir) {
            settings.clipSeconds = step(clipLengths, settings.clipSeconds, dir);
            app.applySettings();
          },
        ),
      ]),
    MenuSection('reset', [
      MenuItem(label: 'setup guide…', run: (_) => app.openTour(), close: true),
      MenuItem(label: 'reset all settings', value: () => app.resetArmed ? 'enter again to confirm' : '', run: (_) => app.resetSettings()),
    ]),
  ]);

  return (menu, settingsMenu);
}

/// Handles common Ctrl/Cmd desktop shortcuts (`Ctrl+O`, `Ctrl+F`, `Ctrl+,`, `Ctrl+L`, etc.)
/// alongside the app's single-key terminal shortcuts.
bool handleCtrlShortcut(AppController app, Keypress key) {
  final kb = HardwareKeyboard.instance;
  if (!(kb.isControlPressed || kb.isMetaPressed) || kb.isAltPressed) return false;
  switch (key.of) {
    case 'o':
      unawaited(app.openFiles());
    case 'f':
      if (app.queueOpen) {
        app.focusQueueSearch();
      } else {
        unawaited(app.openFolder());
      }
    case 'l':
      if (!app.mini) app.toggleQueue();
    case ',':
      if (!app.mini) app.show(app.settingsMenu.open);
    case 'p':
      if (key.shift && !app.mini) {
        app.show(app.pluginsPanel.open);
      } else {
        return false;
      }
    case 't':
      if (key.shift && !app.mini) {
        app.show(app.themes.open);
      } else {
        return false;
      }
    default:
      return false;
  }
  return true;
}
