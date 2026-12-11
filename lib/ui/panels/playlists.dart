import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/widgets.dart';

import '../../app/controller.dart';
import '../../core/models.dart';
import '../../core/plugin_pack.dart';
import '../../core/stats.dart';
import '../../services/dialogs.dart' as dialogs;
import '../../services/files.dart' as files;
import '../../services/online.dart' as online;
import '../../services/paths.dart';
import '../keys.dart';
import '../theme.dart';
import '../widgets.dart';
import 'base.dart';

List<QueueItem> _copy(List<QueueItem> items) => [for (final item in items) item.copy()];
String _tracks(int count) => plural(count, 'track');

/// Saved queues: load one, save the current one under a name, bring in or write out .m3u files.
class Playlists extends PanelModel {
  Playlists(this.app) : playlists = app.store.loadPlaylists();
  final AppController app;
  final Map<String, List<QueueItem>> playlists;
  int selected = 0;

  /// What the text row is asking for: 'name', 'link', or '' when it is hidden.
  String asking = '';

  bool _fetchingLink = false;
  String _downloadName = '';
  String status = '';
  final input = TextEditingController();
  final focus = FocusNode();
  final _rowKeys = <int, GlobalKey>{};

  GlobalKey rowKey(int n) => _rowKeys.putIfAbsent(n, GlobalKey.new);

  int get count => playlists.length;
  List<String> get names => playlists.keys.toList();
  List<SmartList> smart = [];
  int get rows => smart.length + playlists.length;

  String? get _selectedName {
    final n = selected - smart.length;
    return n >= 0 && n < names.length ? names[n] : null;
  }

  Future<void> _loadSmart() async {
    final history = app.stats;
    if (history == null) return;
    try {
      final library = await files.scanLibrary();
      smart = [for (final list in smartLists(library, history)) if (list.tracks.isNotEmpty) list];
    } catch (_) {
      smart = [];
    }
    _clamp();
    notifyListeners();
  }

  @override
  void onOpen() {
    if (!_fetchingLink) status = '';
    _clamp();
    unawaited(_loadSmart());
  }

  @override
  void onClose() => _naming('');

  @override
  void dispose() {
    input.dispose();
    focus.dispose();
    super.dispose();
  }

  void _clamp() => selected = rows == 0 ? 0 : selected.clamp(0, rows - 1);

  void _status(String text) {
    status = text;
    notifyListeners();
  }

  void note(String text) {
    if (isOpen && _fetchingLink && text.isNotEmpty) _status(text);
  }

  void _naming(String what) {
    asking = what;
    if (what.isNotEmpty) {
      input.clear();
      WidgetsBinding.instance.addPostFrameCallback((_) => focus.requestFocus());
    } else {
      focus.unfocus();
      app.rootFocus.requestFocus();
    }
    notifyListeners();
  }

  void _select(int n) {
    selected = n;
    notifyListeners();
    WidgetsBinding.instance.addPostFrameCallback((_) => revealKey(rowKey(n)));
  }

  void keep(String name, List<QueueItem> items) {
    playlists[name] = _copy(items);
    app.store.savePlaylists(playlists);
    refresh();
  }

  void _store(String name, List<QueueItem> items, {bool moveSelection = true}) {
    playlists[name] = _copy(items);
    app.store.savePlaylists(playlists);
    if (moveSelection) {
      _select(smart.length + names.indexOf(name));
    } else {
      notifyListeners();
    }
  }

  void load(bool append) {
    if (selected >= rows) return;
    final saved = _selectedName;
    final name = saved ?? smart[selected].name;
    final items = saved != null
        ? playlists[saved]!
        : [for (final t in smart[selected].tracks) QueueItem(path: t.path, title: t.title, artist: t.artist, duration: t.duration)];
    if (items.isEmpty) return;
    if (append) {
      app.appendQueue(_copy(items));
      _status('Added ${_tracks(items.length)} from "$name" to the queue.');
      return;
    }
    app.replaceQueue(_copy(items));
    close();
    app.toast('playlist $name');
  }

  /// Selects a row without acting on it (a long press on touch screens), for the actions below.
  void pick(int n) {
    _select(n);
  }

  void tap(int n) {
    selected = n;
    load(false);
  }

  void _saveQueue() {
    final name = input.text.trim();
    final queue = app.queue;
    if (name.isEmpty) return;
    _naming('');
    _store(name, queue);
    _status('Saved ${_tracks(queue.length)} as "$name".');
  }

  Future<void> _addLink() async {
    final link = input.text.trim();
    if (link.isEmpty || _fetchingLink) return;
    if (app.downloading) {
      _status('A playlist is already downloading; see the top right.');
      return;
    }
    _naming('');
    _fetchingLink = true;
    _status('Reading the list from Spotify…');
    try {
      final list = await online.listOnline(link);
      if (list.tracks.isEmpty) {
        _status('Spotify showed no tracks at that link. Try signing in via the Spotify plugin for private playlists.');
        return;
      }
      final folder = list.name.isNotEmpty ? list.name : 'spotify playlist';
      final total = list.tracks.length;
      final found = List<QueueItem?>.filled(total, null);
      var items = <QueueItem>[];
      var done = 0;
      var failed = 0;
      var last = '';
      final at = app.settings.parallelFetches;
      final progress = app.startDownload(folder, total);
      _downloadName = folder;
      if (progress == null) {
        _status('A playlist is already downloading; see the top right.');
        return;
      }
      _status('Getting $total tracks for "$folder", $at at a time. This keeps going if you close the box.');
      await app.fetchMany(
        list.tracks,
        folder,
        stop: () => progress.stopping,
        onTrack: (n, path, error) {
          done++;
          final track = list.tracks[n];
          if (path != null) {
            found[n] = QueueItem(path: path, title: track.title, artist: track.artist, duration: track.duration);
            items = found.whereType<QueueItem>().toList();
            if (done % 5 == 0 || done == total) _store(folder, items, moveSelection: false);
          } else {
            failed++;
            last = errorText(error!);
          }
          app.downloadStep(track.title, ok: path != null);
          _status('Got $done of $total for "$folder", $at at a time: ${track.title}');
        },
      );
      if (items.isNotEmpty) {
        _store(folder, items, moveSelection: false);
      }
      var saved = '';
      if (items.isNotEmpty) {
        try {
          saved = await files.savePlaylistFile(folder, items);
        } catch (_) {}
      }
      final where = saved.isNotEmpty ? ' in the folder "${baseName(saved)}"' : '';
      _status(items.isEmpty
          ? 'None of the tracks could be fetched. $last'
          : '${progress.stopping ? 'Stopped. ' : ''}Saved "$folder" with ${_tracks(items.length)}$where.${failed > 0 ? ' $failed could not be fetched.' : ''}');
    } catch (error) {
      _status(errorText(error));
    } finally {
      _fetchingLink = false;
      if (app.download?.name == _downloadName) app.finishDownload();
    }
  }

  Future<void> _import() async {
    try {
      final mobile = Platform.isAndroid || Platform.isIOS;
      final file = await dialogs.pickFilePath(
        title: 'Import a playlist',
        type: mobile ? FileType.any : FileType.custom,
        extensions: mobile ? null : ['m3u', 'm3u8'],
      );
      if (file == null) return;
      final found = await files.readM3u(file);
      if (found.entries.isEmpty) {
        _status('None of the files in that playlist could be found.');
        return;
      }
      _store(found.name, found.entries);
      _status('Imported "${found.name}" with ${_tracks(found.entries.length)}.');
    } catch (_) {
      _status('That playlist could not be read.');
    }
  }

  Future<void> _export() async {
    final name = _selectedName;
    if (name == null) {
      if (selected < smart.length) _status('Load it, then press s to save the queue: a smart list keeps changing.');
      return;
    }
    try {
      final text = files.m3uText(playlists[name]!);
      final bytes = utf8.encode(text);
      final target = await dialogs.saveBytes(
        title: 'Export the playlist',
        fileName: '${files.fileSafe(name, 'playlist')}.m3u',
        bytes: bytes,
        extensions: ['m3u'],
        initialDirectory: await musicDir(),
      );
      if (target == null) return;
      _status('Exported to ${baseName(target)}.');
    } catch (_) {
      _status('The playlist could not be written there.');
    }
  }

  void _deleteSelected() {
    final name = _selectedName;
    if (name == null) {
      if (selected < smart.length) _status('Smart lists come from what you play, so they stay. Saved playlists can be deleted.');
      return;
    }
    playlists.remove(name);
    app.store.savePlaylists(playlists);
    _clamp();
    _status('Deleted "$name".');
  }

  void _askSave() {
    if (app.queue.isEmpty) {
      _status('The queue is empty: there is nothing to save.');
    } else {
      _naming('name');
    }
  }

  @override
  bool handleKey(Keypress key) {
    if (asking.isNotEmpty) {
      if (key.key == 'Enter') {
        asking == 'name' ? _saveQueue() : unawaited(_addLink());
      } else if (key.key == 'Escape') {
        _naming('');
      } else {
        if (!focus.hasFocus) focus.requestFocus();
        return false;
      }
      return true;
    }
    switch (key.of) {
      case 'ArrowUp' || 'ArrowDown':
        if (rows > 0) _select((selected + (key.key == 'ArrowDown' ? 1 : -1) + rows) % rows);
      case 'Enter':
        load(key.shift);
      case 's':
        _askSave();
      case 'a':
        if (!_fetchingLink) _naming('link');
      case 'i':
        unawaited(_import());
      case 'x':
        unawaited(_export());
      case 'Delete' || 'Backspace':
        _deleteSelected();
      case 'Escape' || 'u':
        close();
      default:
        return false;
    }
    return true;
  }
}

class PlaylistsBox extends StatelessWidget {
  const PlaylistsBox(this.panel, {super.key});
  final Playlists panel;

  @override
  Widget build(BuildContext context) {
    final c = Palette.of(context).colors;
    final names = panel.names;
    final naming = panel.asking == 'name';
    final hasSpotify = PluginRegistry.activeForCapability('spotify-playlists') != null;
    final totalRows = panel.smart.length + names.length;
    return BoxFrame(title: 'playlists', widthCh: 68, children: [
      if (panel.asking.isNotEmpty)
        SearchRow(
          prompt: naming ? 'save as' : 'link',
          focusNode: panel.focus,
          field: MonoField(
            controller: panel.input,
            focusNode: panel.focus,
            maxLength: naming ? 60 : 300,
            onSubmitted: (_) => naming ? panel._saveQueue() : unawaited(panel._addLink()),
            placeholder: naming ? 'name for the current queue, then enter' : 'paste a public Spotify playlist or album link, then enter',
          ),
          trailing: ActionButton('ok', onTap: () => naming ? panel._saveQueue() : unawaited(panel._addLink())),
        ),
      Flexible(
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: Ui.row * 4 + 12, maxHeight: Ui.row * 14),
          child: totalRows == 0
              ? Padding(
                  padding: EdgeInsets.symmetric(horizontal: 2 * Ui.ch, vertical: 9),
                  child: Txt(
                    Ui.touch
                        ? 'No playlists yet. Save the queue or import an .m3u file with the buttons below, or connect Spotify.'
                        : 'No playlists yet. Press s to save the queue, i to import an .m3u file, or connect Spotify.',
                    color: c.dim,
                    ellipsis: false,
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  itemCount: totalRows,
                  itemExtent: Ui.row,
                  itemBuilder: (context, idx) {
                    if (idx < panel.smart.length) {
                      final smart = panel.smart[idx];
                      return Hover(
                        key: panel.rowKey(idx),
                        selected: idx == panel.selected,
                        onTap: () => panel.tap(idx),
                        onLongPress: () => panel.pick(idx),
                        padding: EdgeInsets.symmetric(horizontal: 2 * Ui.ch),
                        child: Row(children: [
                          Txt(' *', color: c.dim, ellipsis: false),
                          SizedBox(width: 1.5 * Ui.ch),
                          Expanded(child: Txt(smart.name, color: idx == panel.selected ? c.bright : c.fg)),
                          SizedBox(width: 1.5 * Ui.ch),
                          Txt(_tracks(smart.tracks.length), color: c.dim, ellipsis: false),
                        ]),
                      );
                    }
                    final n = idx - panel.smart.length;
                    final name = names[n];
                    return Hover(
                      key: panel.rowKey(idx),
                      selected: idx == panel.selected,
                      onTap: () => panel.tap(idx),
                      onLongPress: () => panel.pick(idx),
                      padding: EdgeInsets.symmetric(horizontal: 2 * Ui.ch),
                      child: Row(children: [
                        Txt('${n + 1}'.padLeft(2, '0'), color: c.dim, ellipsis: false),
                        SizedBox(width: 1.5 * Ui.ch),
                        Expanded(child: Txt(name, color: idx == panel.selected ? c.bright : c.fg)),
                        SizedBox(width: 1.5 * Ui.ch),
                        Txt(_tracks(panel.playlists[name]!.length), color: c.dim, ellipsis: false),
                      ]),
                    );
                  },
                ),
        ),
      ),
      StatusLine(panel.status),
      ActionBar([
        ActionButton('load', keyName: 'enter', primary: true, enabled: totalRows > 0, onTap: () => panel.load(false)),
        ActionButton('add to queue', keyName: 'shift+enter', enabled: totalRows > 0, onTap: () => panel.load(true)),
        ActionButton('save queue', keyName: 's', enabled: panel.app.queue.isNotEmpty, onTap: panel._askSave),
        ActionButton('import .m3u', keyName: 'i', onTap: () => unawaited(panel._import())),
        ActionButton('spotify link', keyName: 'a', enabled: !panel._fetchingLink, onTap: () => panel._naming('link')),
        ActionButton(
          hasSpotify ? 'my spotify' : 'spotify plugin',
          onTap: () => panel.app.show(hasSpotify ? panel.app.spotifyPanel.open : panel.app.pluginsPanel.open),
        ),
        ActionButton('export', keyName: 'x', enabled: panel._selectedName != null, onTap: () => unawaited(panel._export())),
        ActionButton('delete', keyName: 'del', enabled: panel._selectedName != null, onTap: panel._deleteSelected),
        ActionButton('close', keyName: 'esc', onTap: panel.close),
      ]),
    ]);
  }
}
