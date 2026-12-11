import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;

import '../../app/controller.dart';
import '../../core/models.dart';
import '../../core/plugin_pack.dart';
import '../../services/files.dart' as files;
import '../../services/spotify_plugin.dart';
import '../keys.dart';
import '../theme.dart';
import '../widgets.dart';
import 'base.dart';

/// In-app Spotify Library panel powered by the Spotify marketplace plugin.
class SpotifyPanel extends PanelModel {
  SpotifyPanel(this.app);
  final AppController app;

  SpotifySession session = SpotifySession();
  final _client = SpotifyClient();

  int selected = 0;
  String filter = '';
  bool filtering = false;
  bool busy = false;
  String status = '';

  final filterInput = TextEditingController();
  final filterFocus = FocusNode();
  final _rowKeys = <int, GlobalKey>{};

  GlobalKey rowKey(int n) => _rowKeys.putIfAbsent(n, GlobalKey.new);

  PluginPack? get plugin => PluginRegistry.activeForCapability('spotify-playlists');

  bool get pluginReady => plugin != null;
  bool get signedIn => session.isSignedIn;

  List<SpotifyPlaylistSummary> get shown {
    final needle = filter.toLowerCase();
    if (needle.isEmpty) return session.playlists;
    return [
      for (final p in session.playlists)
        if ('${p.name} ${p.owner} ${p.kind}'.toLowerCase().contains(needle)) p,
    ];
  }

  SpotifyPlaylistSummary? get current {
    final list = shown;
    return list.isEmpty ? null : list[selected.clamp(0, list.length - 1)];
  }

  SpotifySessionStore? _storeFor(PluginPack pack) =>
      app.pluginStoreReady ? SpotifySessionStore(File(p.join(app.pluginStore.folderOf(pack.id).path, 'session.json'))) : null;

  @override
  void onOpen() {
    filter = '';
    filterInput.clear();
    filtering = false;
    selected = 0;
    if (!pluginReady) {
      status = 'Install and enable the Spotify Library plugin to sign in.';
      return;
    }
    unawaited(_loadSaved());
  }

  @override
  void onClose() => _stopFilter();

  @override
  void dispose() {
    filterInput.dispose();
    filterFocus.dispose();
    super.dispose();
  }

  Future<void> loadSavedSession() => _loadSaved();

  Future<void> _loadSaved() async {
    final pack = plugin;
    if (pack == null) return;
    final store = _storeFor(pack);
    if (store == null) return;
    session = await store.load();
    if (session.isSignedIn && session.playlists.isEmpty && !session.isExpired) {
      await refreshLibrary(silent: true);
    } else {
      notifyListeners();
    }
  }

  void _say(String text) {
    status = text;
    notifyListeners();
  }

  /// Opens the in-app WebView for Spotify sign-in (zero developer credentials needed).
  Future<void> login({bool silent = false}) async {
    final pack = plugin;
    if (pack == null) {
      app.show(app.pluginsPanel.open);
      return;
    }
    if (busy) return;
    busy = true;
    _say(silent ? 'Refreshing Spotify session…' : 'Opening Spotify login window…');
    try {
      final captured = await app.runSpotifyWebView(pack, session, silent: silent);
      if (captured == null || !captured.isSignedIn) {
        if (!silent) _say('Spotify sign-in was cancelled.');
        return;
      }
      session = captured;
      if (session.playlists.isEmpty) {
        await _client.fetchLibrary(session).catchError((_) => session.playlists);
      }
      await _storeFor(pack)?.save(session);
      selected = 0;
      _say(session.playlists.isEmpty
          ? 'Signed in${session.displayName.isNotEmpty ? ' as ${session.displayName}' : ''}. Press r to load playlists.'
          : 'Signed in${session.displayName.isNotEmpty ? ' as ${session.displayName}' : ''} (${session.playlists.length} lists).');
    } catch (error) {
      _say(errorText(error));
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<void> refreshLibrary({bool silent = false}) async {
    final pack = plugin;
    if (pack == null || busy) return;
    session.cachedTracks.clear();
    if (!session.isSignedIn || session.isExpired) {
      await login(silent: session.isSignedIn);
      return;
    }
    busy = true;
    if (!silent) _say('Refreshing your Spotify library…');
    var signInAgain = false;
    try {
      final list = await _client.fetchLibrary(session);
      await _storeFor(pack)?.save(session);
      if (list.isEmpty) {
        signInAgain = true;
      } else {
        _say('Loaded ${list.length} playlist${list.length == 1 ? '' : 's'} & collections.');
      }
    } catch (error) {
      _say(errorText(error));
    } finally {
      busy = false;
      notifyListeners();
    }
    // Only once busy is cleared: login() does nothing while it is set.
    if (signInAgain) await login();
  }

  Future<void> logout() async {
    final pack = plugin;
    if (pack == null) return;
    await _storeFor(pack)?.clear();
    await clearDesktopSpotifyCookies(pack.id);
    session = SpotifySession();
    selected = 0;
    _say('Signed out of Spotify.');
  }

  Future<List<OnlineTrack>?> _fetchTracks(SpotifyPlaylistSummary entry) async {
    final pack = plugin;
    if (pack == null) return null;
    if (!session.isSignedIn || session.isExpired) {
      await login(silent: session.isSignedIn);
      if (!session.isSignedIn) return null;
    }
    final tracks = await _client.fetchTracks(
      session,
      entry,
      captureViaWebView: (url, uri) async {
        final res = await app.runSpotifyWebView(pack, session, targetUrl: url, targetUri: uri);
        if (res != null) {
          session = res;
          await _storeFor(pack)?.save(session);
        }
        return res;
      },
    );
    if (tracks.isNotEmpty && entry.trackCount != tracks.length) {
      session.playlists = [
        for (final p in session.playlists)
          if (p.uri == entry.uri)
            SpotifyPlaylistSummary(
              id: p.id,
              uri: p.uri,
              kind: p.kind,
              name: p.name,
              owner: p.owner,
              trackCount: tracks.length,
              coverUrl: p.coverUrl,
              webUrl: p.webUrl,
            )
          else
            p,
      ];
    }
    await _storeFor(pack)?.save(session);
    return tracks;
  }

  /// Opens the selected playlist's tracks inside the Online Search panel so you can browse or pick individual songs.
  Future<void> openSelected() async {
    final entry = current;
    if (entry == null || busy) return;
    busy = true;
    _say('Loading "${entry.name}"…');
    try {
      final tracks = await _fetchTracks(entry);
      if (tracks == null) return;
      if (tracks.isEmpty) {
        _say('"${entry.name}" has no tracks.');
        return;
      }
      app.onlinePanel.loadExternalList(entry.name, tracks, queryHint: entry.webUrl);
      app.show(app.onlinePanel.open);
    } catch (error) {
      _say(errorText(error));
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  /// Downloads every track of the selected playlist straight into `<downloadDir>/<playlistName>/`.
  Future<void> downloadSelected() async {
    final entry = current;
    if (entry == null || busy) return;
    if (app.downloading) {
      _say('A playlist is already downloading; see the top right.');
      return;
    }
    busy = true;
    _say('Loading "${entry.name}"…');
    List<OnlineTrack>? tracks;
    try {
      tracks = await _fetchTracks(entry);
    } catch (error) {
      _say(errorText(error));
    } finally {
      busy = false;
      notifyListeners();
    }
    if (tracks == null || tracks.isEmpty) return;

    final folder = entry.name;
    final total = tracks.length;
    final progress = app.startDownload(folder, total);
    if (progress == null) {
      _say('A playlist is already downloading; see the top right.');
      return;
    }
    final fileList = List<String?>.filled(total, null);
    final finished = List<bool>.filled(total, false);
    var queued = 0;
    var failed = 0;
    _say('Downloading $total tracks from "$folder"… You can close this box.');

    Future<void> flush() async {
      while (queued < total && finished[queued]) {
        final file = fileList[queued++];
        if (file != null) await app.addPaths([file]);
      }
    }

    var flushing = Future<void>.value();
    try {
      await app.fetchMany(
        tracks,
        folder,
        stop: () => progress.stopping,
        onTrack: (n, path, error) {
          finished[n] = true;
          if (path != null) {
            fileList[n] = path;
          } else {
            failed++;
          }
          flushing = flushing.then((_) => flush());
          app.downloadStep(tracks![n].title, ok: path != null);
        },
      );
      await flushing;
      for (var n = queued; n < total; n++) {
        if (fileList[n] != null) await app.addPaths([fileList[n]!]);
      }
      final items = [
        for (var n = 0; n < total; n++)
          if (fileList[n] != null) QueueItem(path: fileList[n]!, title: tracks[n].title, artist: tracks[n].artist, duration: tracks[n].duration),
      ];
      if (items.isNotEmpty) {
        app.playlists.keep(folder, items);
        try {
          await files.savePlaylistFile(folder, items);
        } catch (_) {}
      }
      _say('${progress.stopping ? 'Stopped' : 'Done'}: ${items.length} of $total saved in "$folder".${failed > 0 ? ' $failed failed.' : ''}');
    } finally {
      app.finishDownload();
    }
  }

  void _startFilter() {
    filtering = true;
    filterInput.text = filter;
    WidgetsBinding.instance.addPostFrameCallback((_) => filterFocus.requestFocus());
    notifyListeners();
  }

  void _stopFilter() {
    if (!filtering) return;
    filtering = false;
    filterFocus.unfocus();
    app.rootFocus.requestFocus();
    notifyListeners();
  }

  void onFilter(String text) {
    filter = text.trim();
    selected = 0;
    notifyListeners();
  }

  void _select(int n) {
    final list = shown;
    if (list.isEmpty) return;
    selected = (n + list.length) % list.length;
    notifyListeners();
    WidgetsBinding.instance.addPostFrameCallback((_) => revealKey(rowKey(selected)));
  }

  void tap(int n) {
    final same = selected == n;
    selected = n;
    if (same) {
      unawaited(openSelected());
    } else {
      notifyListeners();
    }
  }

  @override
  bool handleKey(Keypress key) {
    if (filtering) {
      if (key.key == 'Enter' || key.key == 'Escape' || key.key == 'ArrowDown' || key.key == 'ArrowUp') {
        if (key.key == 'Escape') onFilter(filterInput.text = '');
        _stopFilter();
        return true;
      }
      if (!filterFocus.hasFocus) filterFocus.requestFocus();
      return false;
    }
    switch (key.of) {
      case 'ArrowUp':
        _select(selected - 1);
      case 'ArrowDown':
        _select(selected + 1);
      case 'Enter':
        if (!pluginReady) {
          app.show(app.pluginsPanel.open);
        } else if (!signedIn) {
          unawaited(login());
        } else if (key.shift) {
          unawaited(downloadSelected());
        } else {
          unawaited(openSelected());
        }
      case 'l':
        unawaited(login());
      case 'r':
        unawaited(refreshLibrary());
      case 'd':
        unawaited(downloadSelected());
      case 'x':
        unawaited(logout());
      case '/':
        _startFilter();
      case 'Escape':
        close();
      default:
        return false;
    }
    return true;
  }
}

class SpotifyBox extends StatelessWidget {
  const SpotifyBox(this.panel, {super.key});
  final SpotifyPanel panel;

  @override
  Widget build(BuildContext context) {
    final palette = Palette.of(context);
    final c = palette.colors;
    if (!panel.pluginReady) {
      return BoxFrame(title: 'spotify', widthCh: 68, children: [
        Padding(
          padding: EdgeInsets.fromLTRB(2 * Ui.ch, Ui.row, 2 * Ui.ch, Ui.row / 2),
          child: const Txt(
            'The Spotify Library plugin is not installed or enabled.\n\n'
            'Install "Spotify Library" from the Plugins marketplace to log into your Spotify account '
            'and browse or download your private playlists and Liked Songs.',
            ellipsis: false,
          ),
        ),
        ActionBar([
          ActionButton('open plugins', keyName: 'enter', primary: true, onTap: () => panel.app.show(panel.app.pluginsPanel.open)),
          ActionButton('close', keyName: 'esc', onTap: panel.close),
        ]),
      ]);
    }

    final rows = panel.shown;
    return BoxFrame(title: 'spotify', widthCh: 80, children: [
      Padding(
        padding: EdgeInsets.fromLTRB(2 * Ui.ch, 9, 2 * Ui.ch, 6),
        child: Row(children: [
          Expanded(
            child: Txt(
              panel.signedIn
                  ? 'signed in${panel.session.displayName.isNotEmpty ? ' as ${panel.session.displayName}' : ''}'
                  : 'not signed in',
              color: panel.signedIn ? palette.accent : c.dim,
            ),
          ),
          if (panel.signedIn) Txt('${panel.session.playlists.length} lists', color: c.dim, ellipsis: false),
        ]),
      ),
      if (panel.filtering)
        SearchRow(
          prompt: 'filter',
          focusNode: panel.filterFocus,
          field: MonoField(
            controller: panel.filterInput,
            focusNode: panel.filterFocus,
            maxLength: 50,
            onChanged: panel.onFilter,
            onSubmitted: (_) => panel._stopFilter(),
            placeholder: 'playlist or artist name',
          ),
        ),
      Flexible(
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: Ui.row * 6, maxHeight: Ui.row * 14),
          child: !panel.signedIn
              ? Center(
                  child: Padding(
                    padding: EdgeInsets.all(2 * Ui.ch),
                    child: const Txt(
                      'Sign into Spotify in the in-app browser to view your private & public playlists and Liked Songs.',
                      color: null,
                      ellipsis: false,
                    ),
                  ),
                )
              : rows.isEmpty
                  ? Center(child: Txt(panel.busy ? 'Loading…' : 'No playlists found yet. Try refreshing.', color: c.dim))
                  : ListView.builder(
                      itemCount: rows.length,
                      itemExtent: Ui.row,
                      itemBuilder: (context, n) {
                        final entry = rows[n];
                        final selected = n == panel.selected;
                        final count = entry.trackCount > 0 ? '${entry.trackCount} tracks' : entry.kind;
                        return Hover(
                          key: panel.rowKey(n),
                          selected: selected,
                          onTap: () => panel.tap(n),
                          padding: EdgeInsets.symmetric(horizontal: 2 * Ui.ch),
                          child: Row(children: [
                            Txt(entry.kind == 'liked' ? '♥' : (entry.kind == 'album' ? '◎' : '≡'), color: palette.accent, ellipsis: false),
                            SizedBox(width: 1.5 * Ui.ch),
                            Expanded(child: Txt(entry.name, color: selected ? c.bright : c.fg)),
                            if (entry.owner.isNotEmpty) ...[
                              SizedBox(width: Ui.ch),
                              Txt(entry.owner, color: c.dim),
                            ],
                            SizedBox(width: 1.5 * Ui.ch),
                            Txt(count, color: c.dim, ellipsis: false),
                          ]),
                        );
                      },
                    ),
        ),
      ),
      StatusLine(panel.status, ruled: true),
      ActionBar([
        if (!panel.signedIn)
          ActionButton('log in with spotify', keyName: 'enter', primary: true, enabled: !panel.busy, onTap: () => unawaited(panel.login()))
        else ...[
          ActionButton('open tracks', keyName: 'enter', primary: true, enabled: !panel.busy && rows.isNotEmpty, onTap: () => unawaited(panel.openSelected())),
          ActionButton('download all', keyName: 'd', enabled: !panel.busy && rows.isNotEmpty, onTap: () => unawaited(panel.downloadSelected())),
          ActionButton('refresh', keyName: 'r', enabled: !panel.busy, onTap: () => unawaited(panel.refreshLibrary())),
          ActionButton('filter', keyName: '/', onTap: panel._startFilter),
          ActionButton('re-login', keyName: 'l', enabled: !panel.busy, onTap: () => unawaited(panel.login())),
          ActionButton('log out', keyName: 'x', enabled: !panel.busy, onTap: () => unawaited(panel.logout())),
        ],
        ActionButton('close', keyName: 'esc', onTap: panel.close),
      ]),
    ]);
  }
}
