import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/widgets.dart';

import '../../app/controller.dart';
import '../../core/models.dart';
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

  /// A Spotify list is being fetched.
  bool _busy = false;

  /// The panel was closed while fetching: stop after the track in flight.
  bool _cancelled = false;
  String status = '';
  final input = TextEditingController();
  final focus = FocusNode();
  final _rowKeys = <int, GlobalKey>{};

  GlobalKey rowKey(int n) => _rowKeys.putIfAbsent(n, GlobalKey.new);

  /// Number of saved playlists.
  int get count => playlists.length;

  List<String> get names => playlists.keys.toList();

  @override
  void onOpen() {
    if (!_busy) status = '';
    _clamp();
  }

  @override
  void onClose() {
    _naming('');
    if (_busy) _cancelled = true;
  }

  void _clamp() => selected = names.isEmpty ? 0 : selected.clamp(0, names.length - 1);

  void _status(String text) {
    status = text;
    notifyListeners();
  }

  /// Shows a line about work going on elsewhere (an install, say) while this panel waits on it.
  void note(String text) {
    if (isOpen && _busy && text.isNotEmpty) _status(text);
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

  void _store(String name, List<QueueItem> items) {
    playlists[name] = _copy(items);
    app.store.savePlaylists(playlists);
    _select(names.indexOf(name));
  }

  void load(bool append) {
    if (selected >= names.length) return;
    final name = names[selected];
    final items = playlists[name]!;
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

  /// Fetches every track of a Spotify playlist or album into a folder of the list's name inside
  /// the download folder, and saves them as a playlist of that name.
  Future<void> _addLink() async {
    final link = input.text.trim();
    if (link.isEmpty || _busy) return;
    _naming('');
    _busy = true;
    _cancelled = false;
    _status('Reading the list from Spotify…');
    try {
      final list = await online.listOnline(link);
      if (list.tracks.isEmpty) {
        _status('Spotify showed no tracks at that link. Private playlists cannot be read.');
        return;
      }
      // Adding the same list again reuses its folder, so nothing is fetched twice.
      final folder = list.name.isNotEmpty ? list.name : 'spotify playlist';
      var name = folder;
      for (var n = 2; playlists.containsKey(name); n++) {
        name = '$folder ($n)';
      }
      final items = <QueueItem>[];
      var failed = 0;
      var last = '';
      for (var n = 0; n < list.tracks.length; n++) {
        // Closing the panel stops the run after the track in flight; what was fetched is kept.
        if (_cancelled) break;
        final track = list.tracks[n];
        _status('Getting ${n + 1} of ${list.tracks.length} for "$name": ${track.title}');
        try {
          final path = await app.fetchTrack(track, folder);
          items.add(QueueItem(path: path, title: track.title, artist: track.artist, duration: track.duration));
          _store(name, items);
        } catch (error) {
          failed++;
          last = errorText(error);
        }
      }
      // The folder gets the list as an .m3u too, so other players can open it.
      var saved = '';
      if (items.isNotEmpty) {
        try {
          saved = await files.savePlaylistFile(folder, items);
        } catch (_) {}
      }
      final where = saved.isNotEmpty ? ' in the folder "${baseName(saved)}"' : '';
      _status(items.isEmpty
          ? 'None of the tracks could be fetched. $last'
          : '${_cancelled ? 'Stopped. ' : ''}Saved "$name" with ${_tracks(items.length)}$where.${failed > 0 ? ' $failed could not be fetched.' : ''}');
    } catch (error) {
      _status(errorText(error));
    } finally {
      _busy = false;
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
    if (selected >= names.length) return;
    final name = names[selected];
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

  @override
  bool handleKey(Keypress key) {
    if (asking.isNotEmpty) {
      // Typing a name or a link: only enter and escape mean something else.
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
    // While a list is being fetched, the only thing to do is stop it.
    if (_busy && key.key != 'Escape') return true;
    switch (key.of) {
      case 'ArrowUp' || 'ArrowDown':
        if (count > 0) _select((selected + (key.key == 'ArrowDown' ? 1 : -1) + count) % count);
      case 'Enter':
        load(key.shift);
      case 's':
        if (app.queue.isEmpty) {
          _status('The queue is empty: there is nothing to save.');
        } else {
          _naming('name');
        }
      case 'a':
        _naming('link');
      case 'i':
        unawaited(_import());
      case 'x':
        unawaited(_export());
      case 'Delete' || 'Backspace':
        if (selected >= names.length) break;
        final name = names[selected];
        playlists.remove(name);
        app.store.savePlaylists(playlists);
        _clamp();
        _status('Deleted "$name".');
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
    final names = panel.names;
    final naming = panel.asking == 'name';
    return BoxFrame(title: 'playlists', children: [
      if (panel.asking.isNotEmpty)
        SearchRow(
          prompt: naming ? 'save as' : 'link',
          focusNode: panel.focus,
          field: MonoField(
            controller: panel.input,
            focusNode: panel.focus,
            maxLength: naming ? 60 : 300,
            placeholder: naming ? 'name for the current queue, then enter' : 'paste a public Spotify playlist or album link, then enter',
          ),
        ),
      Flexible(
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: Ui.row * 4 + 12),
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (names.isEmpty)
                Padding(
                  padding: EdgeInsets.symmetric(horizontal: 2 * Ui.ch),
                  child: const Txt('No playlists yet. Press s to save the current queue, or i to import an .m3u file.', color: Ui.dim, ellipsis: false),
                ),
              for (var n = 0; n < names.length; n++)
                Hover(
                  key: panel.rowKey(n),
                  selected: n == panel.selected,
                  onTap: () => panel.tap(n),
                  padding: EdgeInsets.symmetric(horizontal: 2 * Ui.ch),
                  child: Row(children: [
                    Txt('${n + 1}'.padLeft(2, '0'), color: Ui.dim, ellipsis: false),
                    SizedBox(width: 1.5 * Ui.ch),
                    Expanded(child: Txt(names[n], color: n == panel.selected ? Ui.bright : Ui.fg)),
                    SizedBox(width: 1.5 * Ui.ch),
                    Txt(_tracks(panel.playlists[names[n]]!.length), color: Ui.dim, ellipsis: false),
                  ]),
                ),
            ]),
          ),
        ),
      ),
      StatusLine(panel.status),
      const Hints([
        ('enter', 'load'),
        ('shift enter', 'add to queue'),
        ('s', 'save queue'),
        ('i', 'import .m3u'),
        ('a', 'add Spotify link'),
        ('x', 'export'),
        ('del', 'delete'),
        ('esc', 'close'),
      ]),
    ]);
  }
}
